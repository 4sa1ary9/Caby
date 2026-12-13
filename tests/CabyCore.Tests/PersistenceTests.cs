using System.Text;
using CabyCore.Domain;
using CabyCore.Models;
using CabyCore.Persistence;
using Microsoft.Data.Sqlite;
using Xunit;

namespace CabyCore.Tests;

public sealed class PersistenceTests : IDisposable
{
    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-01-01T00:00:00Z");
    private const string Secret = "fake-caby-test-api-key";
    private readonly string directory = Path.Combine(AppContext.BaseDirectory, "caby-test-" + Guid.NewGuid().ToString("N"));
    private readonly Curriculum catalog = new()
    {
        Tracks = [new Track("A", "A"), new Track("B", "B")],
        Topics = [new Topic("a", "A", "A topic"), new Topic("b", "B", "B topic")]
    };

    public void Dispose()
    {
        if (Directory.Exists(directory))
            Directory.Delete(directory, recursive: true);
    }

    [Fact]
    public void DatabaseMigratesAndRollsBackForeignKeyFailure()
    {
        var store = new DataStore(directory, catalog);
        using var db = Open(store);
        using var query = db.CreateCommand();
        query.CommandText = "PRAGMA user_version";
        Assert.Equal(1L, query.ExecuteScalar());
        query.CommandText = "PRAGMA journal_mode";
        Assert.Equal("wal", query.ExecuteScalar());

        Assert.Throws<SqliteException>(() => store.SetMastery(["a", "missing"], MasteryState.Familiar));
        Assert.Empty(store.LoadKnowledge().Mastery);

        store.SetMastery(["a"], MasteryState.Understood);
        store.RecordReview(new ReviewRecord { TopicId = "a", ReviewedAt = Now });
        var knowledge = store.LoadKnowledge();
        Assert.Equal(MasteryState.Understood, Assert.Single(knowledge.Mastery).State);
        Assert.Equal(Now, Assert.Single(knowledge.Reviews).ReviewedAt);
    }

    [Fact]
    public void UninitializedDatabaseWithExistingFileDoesNotCreateBackup()
    {
        Directory.CreateDirectory(directory);
        var path = Path.Combine(directory, "caby.db");
        using (var db = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = path, Pooling = false }.ToString()))
        {
            db.Open();
            using var command = db.CreateCommand();
            command.CommandText = "PRAGMA application_id = 42";
            command.ExecuteNonQuery();
        }

        Assert.True(new FileInfo(path).Length > 0);
        var store = new DataStore(directory, catalog);
        Assert.Empty(store.Backups());
        Assert.Equal(catalog.Topics.Length, store.LoadKnowledge().Catalog.Topics.Length);
    }

    [Fact]
    public void BuiltInCatalogUpgradeKeepsLearnerRecordsAndUserItems()
    {
        const string addedConcept = "concept.js_scope";
        var latest = Curriculum.LoadBundled();
        KnowledgeTransfer.Validate(new KnowledgeData { Catalog = latest });
        var previous = latest with
        {
            Version = latest.Version - 1,
            Topics = latest.Topics.Select(topic => topic.Id == "python.regex"
                ? topic with { Name = "旧名称", ParentId = "python.basics" }
                : topic.ConceptId == addedConcept ? topic with { ConceptId = null } : topic).ToArray(),
            Concepts = latest.Concepts.Where(concept => concept.Id != addedConcept).ToArray(),
            InheritanceRules = latest.InheritanceRules.Select((rule, index) => index == 0
                ? rule with
                {
                    IsEnabled = !rule.IsEnabled,
                    AllowedConceptIds = rule.AllowedConceptIds.Where(id => id != addedConcept && id != "concept.ternary").ToArray()
                }
                : rule).ToArray()
        };

        var store = new DataStore(directory, previous);
        var knowledge = store.LoadKnowledge();
        var custom = knowledge.Catalog.AddCustomTrack(new Track("sql", "SQL"), copyGeneralTopics: true);
        custom = custom with
        {
            Topics = [.. custom.Topics, new Topic("python.user.note", "python", "自建知识点") { ParentId = "python.regex" }]
        };
        store.SaveKnowledge(knowledge with
        {
            Catalog = custom,
            Mastery = [new("python.regex", MasteryState.Familiar), new("sql.closure", MasteryState.DirectMastered)],
            Reviews = [new ReviewRecord { TopicId = "python.regex", ReviewedAt = Now }]
        });
        var before = store.LoadKnowledge();

        var upgraded = new DataStore(directory).LoadKnowledge();
        Assert.Equal(latest.Version, upgraded.Catalog.Version);
        Assert.Equal(latest.Topics.Select(Shape), upgraded.Catalog.Topics.Take(latest.Topics.Length).Select(Shape));
        Assert.Equal(before.Catalog.Topics.Where(topic => topic.Origin != CurriculumOrigin.BuiltIn).Select(topic => topic.Id),
            upgraded.Catalog.Topics.Skip(latest.Topics.Length).Select(topic => topic.Id));
        Assert.Equal(latest.Tracks.Select(track => track.Id).Append("sql"), upgraded.Catalog.Tracks.Select(track => track.Id));
        Assert.Equal(before.Catalog.InheritanceRules.Select((rule, index) =>
                (rule.SourceTrackId, rule.TargetTrackId, rule.IsEnabled,
                    string.Join(",", index == 0 ? rule.AllowedConceptIds.Append(addedConcept) : rule.AllowedConceptIds))),
            upgraded.Catalog.InheritanceRules.Select(rule =>
                (rule.SourceTrackId, rule.TargetTrackId, rule.IsEnabled, string.Join(",", rule.AllowedConceptIds))));
        Assert.Equal(before.Mastery, upgraded.Mastery);
        Assert.Equal(before.Reviews, upgraded.Reviews);

        static (string, string, string?, string?) Shape(Topic topic) => (topic.Id, topic.Name, topic.ParentId, topic.ConceptId);
    }

    [Fact]
    public void OnlineBackupIncludesWalAndRestoreClearsOnlyChangedAddresses()
    {
        var store = new DataStore(directory, catalog);
        using var walConnection = Open(store);
        using var reader = walConnection.BeginTransaction(deferred: true);
        using (var select = walConnection.CreateCommand())
        {
            select.Transaction = reader;
            select.CommandText = "SELECT COUNT(*) FROM api_profiles";
            Assert.Equal(0L, select.ExecuteScalar());
        }

        var secrets = new SecretStore(directory);
        var moved = new ApiProfile { Name = "Moved", BaseUrl = "https://old.example" };
        var same = new ApiProfile { Name = "Stable", BaseUrl = "https://same.example" };
        store.SaveProfile(moved);
        store.SaveProfile(same);
        store.SetMastery(["a"], MasteryState.DirectMastered);
        Assert.True(File.Exists(store.DatabasePath + "-wal"));
        var backup = store.Backup();
        reader.Commit();

        store.SaveProfile(moved with { BaseUrl = "https://new.example" });
        store.SetMastery(["a"], MasteryState.Familiar);
        secrets.SetKey(moved.Id, Secret);
        secrets.SetKey(same.Id, Secret);
        Assert.False(Encoding.UTF8.GetString(File.ReadAllBytes(backup)).Contains(Secret, StringComparison.Ordinal));

        var reopened = new DataStore(directory);
        Assert.Equal(2, reopened.Backups().Length);
        Assert.Equal(["Moved"], reopened.Restore(backup, secrets));
        Assert.Null(secrets.GetKey(moved.Id));
        Assert.Equal(Secret, secrets.GetKey(same.Id));
        Assert.Equal(moved.BaseUrl, Assert.Single(reopened.LoadProfiles(), profile => profile.Id == moved.Id).BaseUrl);
        Assert.Equal(MasteryState.DirectMastered, Assert.Single(reopened.LoadKnowledge().Mastery).State);

        var latest = Enumerable.Range(0, 6).Select(_ => reopened.Backup()).ToArray();
        Assert.Equal(latest.TakeLast(5).Reverse(), reopened.Backups());
    }

    [Fact]
    public void RestoreRollsBackEarlierCredentialRemovalWhenAnotherKeyCannotBeCleared()
    {
        var store = new DataStore(directory, catalog);
        var first = new ApiProfile { BaseUrl = "https://first.example" };
        var second = new ApiProfile { BaseUrl = "https://second.example" };
        store.SaveProfile(first);
        store.SaveProfile(second);
        var backup = store.Backup();

        store.SaveProfile(first with { BaseUrl = "https://current-first.example" });
        store.SaveProfile(second with { BaseUrl = "https://current-second.example" });
        var secrets = new SecretStore(directory);
        secrets.SetKey(first.Id, Secret);
        secrets.SetKey(second.Id, Secret);

        Assert.Throws<IOException>(() => store.Restore(backup, new DenyClear(secrets, second.Id)));
        Assert.Equal(Secret, secrets.GetKey(first.Id));
        Assert.Equal(Secret, secrets.GetKey(second.Id));
        Assert.Equal("https://current-first.example", store.LoadProfiles()[0].BaseUrl);
    }

    [Fact]
    public void DeviceSettingsRetainDefaultsAndReplaceTheWholeFile()
    {
        var store = new DataStore(directory, catalog);
        string path = Path.Combine(directory, "device-settings.json");
        File.WriteAllText(path, """{"onboardingCompleted":true,"panelPinned":true}""");
        var old = store.LoadDeviceSettings();
        Assert.Equal(DeviceSettings.DefaultSidebarWidth, old.SidebarWidth);
        Assert.True(old.OnboardingCompleted);
        Assert.Equal("Alt+C", old.Shortcuts["selection"]);

        var bounds = new RectD(-450, 50, 500, 400);
        store.SaveDeviceSettings(old with { SidebarWidth = 410, WindowBounds = bounds, Theme = Theme.Dark, LaunchAtLogin = true });
        Assert.Throws<ArgumentException>(() => store.SaveDeviceSettings(old with { SidebarWidth = double.NaN }));
        var saved = store.LoadDeviceSettings();
        Assert.Equal(bounds, saved.WindowBounds);
        Assert.Equal(410, saved.SidebarWidth);
        Assert.Equal(Theme.Dark, saved.Theme);
        Assert.True(saved.LaunchAtLogin);
        Assert.Empty(Directory.EnumerateFiles(directory, "*.tmp"));
    }

    [Fact]
    public void CacheUsesExactPromptProfileAndPartitionWithThirtyDayExpiry()
    {
        var store = new DataStore(directory, catalog);
        var profile = new ApiProfile { BaseUrl = " https://example.com/v1/// ", ModelId = "a" };
        var input = new PromptInput("  x\r\n", [TeachingSection.Overview]);
        var prompt = PromptBuilder.Build(input);
        var key = new TeachingCacheKey(TeachingPartition.Overview, prompt, catalog.Version, InheritancePolicy.BriefSyntax, profile);
        var normalized = new TeachingCacheKey(TeachingPartition.Overview, prompt, catalog.Version, InheritancePolicy.BriefSyntax,
            profile with { BaseUrl = "https://example.com/v1" });
        Assert.Equal(key.ToBytes(), normalized.ToBytes());

        store.CacheResult(Overview with { CompletedSections = [] }, key, Now);
        store.CacheResult(Overview with { Status = TeachingStatus.Partial }, key, Now);
        Assert.Null(store.CachedResult(key, Now));

        store.CacheResult(Overview, key, Now);
        Assert.Equal("result", store.CachedResult(normalized, Now)?.Overview);
        Assert.Null(store.CachedResult(key, Now, enabled: false));
        Assert.Null(store.CachedResult(key, Now, bypass: true));
        Assert.Null(store.CachedResult(key with { Input = PromptBuilder.Build(input with { Source = "x" }).User }, Now));
        Assert.Null(store.CachedResult(key with { Input = PromptBuilder.Build(input with
            { AuthorizedContext = new PromptContext("before x") }).User }, Now));
        Assert.Null(store.CachedResult(key with { ThinkingEffort = ThinkingEffort.Medium }, Now));
        Assert.Null(store.CachedResult(key with { Partition = TeachingPartition.Syntax }, Now));
        Assert.Null(store.CachedResult(key with { PromptVersion = key.PromptVersion + 1 }, Now));
        Assert.NotNull(store.CachedResult(key, Now.AddDays(29)));
        Assert.Null(store.CachedResult(key, Now.AddDays(30)));
        store.ClearCache();
        Assert.Null(store.CachedResult(key, Now));
    }

    [Fact]
    public void CacheEvictsTheLeastRecentlyReadEntryAtCapacity()
    {
        var store = new DataStore(directory, catalog);
        var kept = new TeachingCacheKey { Input = "kept" };
        store.CacheResult(Overview, kept, Now);

        using (var db = Open(store))
        using (var transaction = db.BeginTransaction())
        using (var insert = db.CreateCommand())
        {
            insert.Transaction = transaction;
            insert.CommandText = """
                INSERT INTO explanation_cache(key, last_used_at, expires_at, payload)
                SELECT $key, last_used_at, expires_at, payload FROM explanation_cache
                WHERE key = $seed
                """;
            var key = insert.Parameters.Add("$key", SqliteType.Blob);
            insert.Parameters.AddWithValue("$seed", kept.ToBytes());
            for (int i = 1; i < 500; i++)
            {
                key.Value = (kept with { Input = i.ToString() }).ToBytes();
                insert.ExecuteNonQuery();
            }
            transaction.Commit();
        }

        Assert.NotNull(store.CachedResult(kept, Now));
        store.CacheResult(Overview, kept with { Input = "overflow" }, Now);
        Assert.NotNull(store.CachedResult(kept, Now));
        Assert.Null(store.CachedResult(kept with { Input = "1" }, Now));
        Assert.NotNull(store.CachedResult(kept with { Input = "2" }, Now));

        using var connection = Open(store);
        using var count = connection.CreateCommand();
        count.CommandText = "SELECT COUNT(*) FROM explanation_cache";
        Assert.Equal(500L, count.ExecuteScalar());
    }

    [Fact]
    public void HistoryKeepsNewestItemsAndSupportsIndividualAndFullDeletion()
    {
        var store = new DataStore(directory, catalog);
        var old = new TeachingHistoryEntry { SavedAt = Now, Source = "\tx\n", Result = Overview };
        var current = old with { Id = Guid.NewGuid(), SavedAt = Now.AddSeconds(1) };
        var newest = old with { Id = Guid.NewGuid(), SavedAt = Now.AddSeconds(2) };
        foreach (var entry in new[] { current, newest, old })
            store.SaveHistory(entry, limit: 2);

        Assert.Equal([newest.Id, current.Id], store.LoadHistory().Select(entry => entry.Id));
        Assert.Equal(old.Source, store.LoadHistory()[0].Source);
        store.DeleteHistory(current.Id);
        Assert.Equal(newest.Id, Assert.Single(store.LoadHistory()).Id);
        store.SaveHistory(old, limit: 1, enabled: false);
        Assert.Equal(newest.Id, Assert.Single(store.LoadHistory()).Id);
        store.ClearHistory();
        Assert.Empty(store.LoadHistory());
    }

    [Fact]
    public void KnowledgePreviewAndImportUseStableIdsAndLeaveSecretsOutsideTheDocument()
    {
        var store = new DataStore(directory, catalog);
        var profile = new ApiProfile { BaseUrl = "https://api.example", Name = "Cloud" };
        var secrets = new SecretStore(directory);
        store.SaveProfile(profile);
        secrets.SetKey(profile.Id, Secret);
        if (!OperatingSystem.IsWindows())
            Assert.Equal(UnixFileMode.UserRead | UnixFileMode.UserWrite,
                File.GetUnixFileMode(Path.Combine(directory, "secrets.json")));

        store.SetMastery(["a"], MasteryState.Understood);
        store.RecordReview(new ReviewRecord { TopicId = "a", ReviewedAt = Now });
        store.SaveDeviceSettings(new DeviceSettings { SidebarWidth = 420 });
        store.SaveHistory(new TeachingHistoryEntry { Result = Overview, Source = "test-history-marker" }, 5);
        var export = Encoding.UTF8.GetString(KnowledgeTransfer.Export(store.LoadKnowledge()));
        Assert.DoesNotContain(Secret, export, StringComparison.Ordinal);
        Assert.DoesNotContain("test-history-marker", export, StringComparison.Ordinal);
        Assert.DoesNotContain("https://api.example", export, StringComparison.Ordinal);
        Assert.DoesNotContain("sidebarWidth", export, StringComparison.Ordinal);

        var incoming = new KnowledgeData
        {
            Catalog = new Curriculum
            {
                Tracks = [catalog.Tracks[0], new Track("C", "C")],
                Topics = [catalog.Topics[0], new Topic("c", "C", "C topic")]
            },
            Mastery = [new MasteryRecord("a", MasteryState.Familiar)]
        };
        byte[] document = KnowledgeTransfer.Export(incoming);

        var preview = store.PreviewImport(document);
        Assert.Equal(1, preview.NewTracks);
        Assert.Equal(1, preview.NewTopics);
        Assert.Equal(["a"], preview.Conflicts);
        Assert.Equal(MasteryState.Understood, Assert.Single(store.ImportKnowledge(document).Mastery).State);
        Assert.Equal(MasteryState.Familiar, Assert.Single(store.ImportKnowledge(document, KnowledgeImportStrategy.PreferImported).Mastery).State);
        Assert.NotEmpty(store.LoadKnowledge().Reviews);
        store.ImportKnowledge(document, KnowledgeImportStrategy.Replace);
        Assert.Equal(["a", "c"], store.LoadKnowledge().Catalog.Topics.Select(topic => topic.Id));
        Assert.Empty(store.LoadKnowledge().Reviews);
        Assert.Equal(profile.Id, Assert.Single(store.LoadProfiles()).Id);
        Assert.Equal(Secret, secrets.GetKey(profile.Id));
    }

    [Fact]
    public void InvalidKnowledgeAndMergeCyclesLeaveThePriorDatabaseIntact()
    {
        var store = new DataStore(directory, catalog);
        store.SaveKnowledge(new KnowledgeData
        {
            Catalog = catalog with { InheritanceRules = [new InheritanceRule("A", "B")] }
        });
        var incoming = new KnowledgeData
        {
            Catalog = catalog with { InheritanceRules = [new InheritanceRule("B", "A")] }
        };

        Assert.Throws<MasteryRuleException>(() => store.ImportKnowledge(KnowledgeTransfer.Export(incoming)));
        var parentCycle = catalog.Topics[0] with { ParentId = "a" };
        Assert.Throws<DataStoreException>(() => store.ImportKnowledge(KnowledgeTransfer.Export(incoming with
        {
            Catalog = catalog with { Topics = [parentCycle] }
        })));
        Assert.Throws<DataStoreException>(() => store.ImportKnowledge(KnowledgeTransfer.Export(incoming with
        {
            Catalog = catalog with { Topics = [catalog.Topics[0], catalog.Topics[0]] }
        })));
        Assert.Throws<DataStoreException>(() => store.ImportKnowledge("""{"version":1,"knowledge":{}}"""u8));
        Assert.Equal("A", Assert.Single(store.LoadKnowledge().Catalog.InheritanceRules).SourceTrackId);
    }

    private static SqliteConnection Open(DataStore store)
    {
        var connection = new SqliteConnection(new SqliteConnectionStringBuilder
        {
            DataSource = store.DatabasePath, Mode = SqliteOpenMode.ReadWrite, Pooling = false
        }.ToString());
        connection.Open();
        return connection;
    }

    private sealed class DenyClear(ISecretStore secrets, Guid deniedId) : ISecretStore
    {
        public string? GetKey(Guid profileId) => secrets.GetKey(profileId);

        public void SetKey(Guid profileId, string? key)
        {
            if (profileId == deniedId && key is null)
                throw new IOException("Test credential write failure.");
            secrets.SetKey(profileId, key);
        }
    }

    private static TeachingResult Overview => new()
    {
        Overview = "result",
        CompletedSections = [TeachingSection.Overview],
        Status = TeachingStatus.Structured
    };
}
