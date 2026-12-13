using System.Text.Json;
using System.Text.Json.Serialization.Metadata;
using CabyCore.Domain;
using CabyCore.Models;
using Microsoft.Data.Sqlite;

namespace CabyCore.Persistence;

public sealed partial class DataStore
{
    private const int SchemaVersion = 1;
    private const int BackupLimit = 5;
    private readonly object gate = new();
    private readonly string settingsPath;
    private readonly string backupDirectory;

    public string DatabasePath { get; }

    public static string ApplicationDirectory() =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Caby");

    public DataStore(string? directory = null, Curriculum? catalog = null)
    {
        directory = Path.GetFullPath(directory ?? ApplicationDirectory());
        Directory.CreateDirectory(directory);
        DatabasePath = Path.Combine(directory, "caby.db");
        settingsPath = Path.Combine(directory, "device-settings.json");
        backupDirectory = Path.Combine(directory, "backups");

        bool existed = File.Exists(DatabasePath) && new FileInfo(DatabasePath).Length > 0;
        using var db = Open(DatabasePath, SqliteOpenMode.ReadWriteCreate);
        int version = Version(db);
        if (version > SchemaVersion)
            throw UnsupportedVersion(version);
        if (existed && version > 0)
            CreateBackup(db);

        Execute(db, null, "PRAGMA journal_mode = WAL");
        if (version == 0)
        {
            var initial = new KnowledgeData { Catalog = catalog ?? Curriculum.LoadBundled() };
            KnowledgeTransfer.Validate(initial);
            using var transaction = db.BeginTransaction();
            Execute(db, transaction, InitialSchema);
            WriteKnowledge(db, transaction, initial);
            Execute(db, transaction, $"PRAGMA user_version = {SchemaVersion}");
            transaction.Commit();
        }
        else
        {
            UpgradeCatalog(db, catalog);
        }
    }

    /// <summary>已有数据库的清单版本低于内置版本时，在启动备份之后换成新版内置项，保留学习记录、规则开关与用户自建项。</summary>
    private static void UpgradeCatalog(SqliteConnection db, Curriculum? catalog)
    {
        var stored = ReadRows(db, null, CabyJsonContext.Default.KnowledgeMetadata, "SELECT payload FROM learner_profile")
            .SingleOrDefault();
        if (stored is null || stored.CatalogVersion >= (catalog?.Version ?? Curriculum.BundledVersion))
            return;

        using var transaction = db.BeginTransaction();
        var knowledge = ReadKnowledge(db, transaction);
        var upgraded = knowledge with { Catalog = knowledge.Catalog.UpgradedTo(catalog ?? Curriculum.LoadBundled()) };
        KnowledgeTransfer.Validate(upgraded);
        WriteKnowledge(db, transaction, upgraded);
        transaction.Commit();
    }

    public KnowledgeData LoadKnowledge() => WithDatabase(db =>
    {
        using var transaction = db.BeginTransaction(deferred: true);
        var knowledge = ReadKnowledge(db, transaction);
        transaction.Commit();
        return knowledge;
    });

    public void SaveKnowledge(KnowledgeData knowledge)
    {
        KnowledgeTransfer.Validate(knowledge);
        WithDatabase(db =>
        {
            using var transaction = db.BeginTransaction();
            WriteKnowledge(db, transaction, knowledge);
            transaction.Commit();
        });
    }

    public KnowledgeImportPreview PreviewImport(ReadOnlySpan<byte> document) =>
        KnowledgeTransfer.Preview(KnowledgeTransfer.Read(document), LoadKnowledge());

    public KnowledgeData ImportKnowledge(ReadOnlySpan<byte> document, KnowledgeImportStrategy strategy = KnowledgeImportStrategy.PreferLocal)
    {
        var incoming = KnowledgeTransfer.Read(document);
        return WithDatabase(db =>
        {
            using var transaction = db.BeginTransaction();
            var applied = KnowledgeTransfer.Apply(incoming, ReadKnowledge(db, transaction), strategy);
            WriteKnowledge(db, transaction, applied);
            transaction.Commit();
            return applied;
        });
    }

    public void SetMastery(IEnumerable<string> topicIds, MasteryState? state) => WithDatabase(db =>
    {
        if (state is { } value && !Enum.IsDefined(value))
            throw new ArgumentOutOfRangeException(nameof(state));

        using var transaction = db.BeginTransaction();
        foreach (string id in topicIds)
        {
            if (state is { } explicitState)
                WriteMastery(db, transaction, new MasteryRecord(id, explicitState));
            else
                Execute(db, transaction, "DELETE FROM mastery_records WHERE topic_id = $id", ("$id", id));
        }
        transaction.Commit();
    });

    public void RecordReview(ReviewRecord review) => WithDatabase(db => WriteReview(db, null, review));

    public ApiProfile[] LoadProfiles() => WithDatabase(db => ReadProfiles(db));

    public void SaveProfile(ApiProfile profile)
    {
        if (profile.Id == Guid.Empty)
            throw new DataStoreException("服务配置 ID 不能为空。");
        WithDatabase(db => Execute(db, null, """
            INSERT INTO api_profiles(id, payload) VALUES ($id, $payload)
            ON CONFLICT(id) DO UPDATE SET payload = excluded.payload
            """, ("$id", profile.Id.ToString("D")), ("$payload", Payload(profile, CabyJsonContext.Default.ApiProfile))));
    }

    public void DeleteProfile(Guid id) => WithDatabase(db =>
        Execute(db, null, "DELETE FROM api_profiles WHERE id = $id", ("$id", id.ToString("D"))));

    public DeviceSettings LoadDeviceSettings()
    {
        try
        {
            return JsonSerializer.Deserialize(File.ReadAllBytes(settingsPath), CabyJsonContext.Default.DeviceSettings)
                ?? throw new DataStoreException("本机设置文件格式无效。");
        }
        catch (FileNotFoundException)
        {
            return new DeviceSettings();
        }
        catch (JsonException error)
        {
            throw new DataStoreException("本机设置文件格式无效。", error);
        }
    }

    public void SaveDeviceSettings(DeviceSettings settings) =>
        WriteAtomic(settingsPath, Payload(settings, CabyJsonContext.Default.DeviceSettings));

    public string[] Backups() => Directory.Exists(backupDirectory)
        ? Directory.EnumerateFiles(backupDirectory, "caby-*.db").OrderDescending(StringComparer.Ordinal).ToArray()
        : [];

    public string Backup() => WithDatabase(CreateBackup);

    public string[] Restore(string backupPath, ISecretStore secrets)
    {
        backupPath = Path.GetFullPath(backupPath);
        if (string.Equals(backupPath, DatabasePath, OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal))
            throw new DataStoreException("请选择独立的数据库备份。");

        return WithDatabase(db =>
        {
            using var source = Open(backupPath, SqliteOpenMode.ReadOnly);
            using var snapshot = source.BeginTransaction(deferred: true);
            var restored = ValidateBackup(source, snapshot);
            var previous = ReadProfiles(db).ToDictionary(profile => profile.Id);
            var changes = restored.Where(profile =>
                !previous.TryGetValue(profile.Id, out var old) || old.BaseUrl != profile.BaseUrl).ToArray();
            var cleared = new Dictionary<Guid, string>();

            try
            {
                foreach (var profile in changes)
                {
                    if (secrets.GetKey(profile.Id) is { } key)
                    {
                        secrets.SetKey(profile.Id, null);
                        cleared.Add(profile.Id, key);
                    }
                }
                source.BackupDatabase(db);
            }
            catch (Exception error)
            {
                var failures = new List<Exception> { error };
                foreach (var (id, key) in cleared)
                {
                    try { secrets.SetKey(id, key); }
                    catch (Exception failure) { failures.Add(failure); }
                }
                if (failures.Count > 1)
                    throw new DataStoreException("备份恢复失败，部分凭据未能恢复。", new AggregateException(failures));
                throw;
            }

            return changes.Where(profile => profile.RequiresKey || cleared.ContainsKey(profile.Id))
                .Select(profile => profile.Name).ToArray();
        });
    }

    internal static void WriteAtomic(string path, ReadOnlySpan<byte> data, bool privateFile = false)
    {
        string temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            var options = new FileStreamOptions { Mode = FileMode.CreateNew, Access = FileAccess.Write };
            if (privateFile && !OperatingSystem.IsWindows())
                options.UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite;

            using (var stream = new FileStream(temporary, options))
            {
                stream.Write(data);
                stream.Flush(flushToDisk: true);
            }
            File.Move(temporary, path, overwrite: true);
        }
        finally
        {
            File.Delete(temporary);
        }
    }

    private T WithDatabase<T>(Func<SqliteConnection, T> action)
    {
        lock (gate)
        {
            using var db = Open(DatabasePath, SqliteOpenMode.ReadWrite);
            return action(db);
        }
    }

    private void WithDatabase(Action<SqliteConnection> action) => WithDatabase(db =>
    {
        action(db);
        return true;
    });

    private string CreateBackup(SqliteConnection db)
    {
        Directory.CreateDirectory(backupDirectory);
        string name = FormattableString.Invariant($"caby-{DateTime.UtcNow.Ticks:D19}-{Guid.NewGuid():N}.db");
        string path = Path.Combine(backupDirectory, name);
        string temporary = path + ".tmp";
        try
        {
            using (var target = Open(temporary, SqliteOpenMode.ReadWriteCreate))
            {
                db.BackupDatabase(target);
                Execute(target, null, "PRAGMA journal_mode = DELETE");
            }
            File.Move(temporary, path);
            foreach (string old in Backups().Skip(BackupLimit))
                File.Delete(old);
            return path;
        }
        finally
        {
            File.Delete(temporary);
        }
    }

    private static ApiProfile[] ValidateBackup(SqliteConnection db, SqliteTransaction snapshot)
    {
        int version = Version(db, snapshot);
        if (version != SchemaVersion)
            throw UnsupportedVersion(version);
        using var integrity = Command(db, snapshot, "PRAGMA quick_check");
        using var foreignKeys = Command(db, snapshot, "PRAGMA foreign_key_check");
        if (integrity.ExecuteScalar() is not "ok" || foreignKeys.ExecuteScalar() is not null)
            throw new DataStoreException("数据库备份完整性检查失败。");

        KnowledgeTransfer.Validate(ReadKnowledge(db, snapshot));
        var profiles = ReadProfiles(db, snapshot);
        if (profiles.Any(profile => profile.Id == Guid.Empty || profile.BaseUrl is null)
            || profiles.Select(profile => profile.Id).Distinct().Count() != profiles.Length)
            throw new DataStoreException("数据库备份中的服务配置无效。");

        Execute(db, snapshot, """
            SELECT value FROM aliases LIMIT 0;
            SELECT concept_id FROM inheritance_allowlists LIMIT 0;
            SELECT created_at, payload FROM explanation_history LIMIT 0;
            SELECT key, last_used_at, expires_at, payload FROM explanation_cache LIMIT 0;
            """);
        return profiles;
    }

    private static DataStoreException UnsupportedVersion(int version) =>
        new($"此版本的 Caby 无法打开版本 {version} 的数据库。");

    private static SqliteConnection Open(string path, SqliteOpenMode mode)
    {
        var connection = new SqliteConnection(new SqliteConnectionStringBuilder
        {
            DataSource = path,
            Mode = mode,
            Pooling = false,
            ForeignKeys = true
        }.ToString());
        try
        {
            connection.Open();
            return connection;
        }
        catch
        {
            connection.Dispose();
            throw;
        }
    }

    private static int Version(SqliteConnection db, SqliteTransaction? transaction = null)
    {
        using var command = Command(db, transaction, "PRAGMA user_version");
        return Convert.ToInt32(command.ExecuteScalar());
    }

    private static ApiProfile[] ReadProfiles(SqliteConnection db, SqliteTransaction? transaction = null) =>
        ReadRows(db, transaction, CabyJsonContext.Default.ApiProfile, "SELECT payload FROM api_profiles ORDER BY rowid");

    private static KnowledgeData ReadKnowledge(SqliteConnection db, SqliteTransaction? transaction)
    {
        var json = CabyJsonContext.Default;
        var metadata = ReadRows(db, transaction, json.KnowledgeMetadata, "SELECT payload FROM learner_profile").SingleOrDefault()
            ?? throw new DataStoreException("数据库缺少学习画像。");

        return new KnowledgeData
        {
            Catalog = new Curriculum
            {
                Version = metadata.CatalogVersion,
                Tracks = ReadRows(db, transaction, json.Track, "SELECT payload FROM tracks ORDER BY rowid"),
                Topics = ReadRows(db, transaction, json.Topic, "SELECT payload FROM topics ORDER BY rowid"),
                Concepts = metadata.Concepts,
                InheritanceRules = ReadRows(db, transaction, json.InheritanceRule, "SELECT payload FROM inheritance_rules ORDER BY rowid"),
                DefaultSyncConceptIds = metadata.DefaultSyncConceptIds
            },
            Learner = metadata.Learner,
            TeachingLanguage = metadata.TeachingLanguage,
            KeepsEnglishTerms = metadata.KeepsEnglishTerms,
            InheritancePolicy = metadata.InheritancePolicy,
            SyncEnabled = metadata.SyncEnabled,
            SyncGroups = ReadRows(db, transaction, json.ConceptSyncGroup, "SELECT payload FROM sync_groups ORDER BY rowid"),
            Mastery = ReadRows(db, transaction, json.MasteryRecord, "SELECT payload FROM mastery_records ORDER BY topic_id"),
            Reviews = ReadRows(db, transaction, json.ReviewRecord, "SELECT payload FROM review_records ORDER BY reviewed_at DESC, rowid DESC")
        };
    }

    private static void WriteKnowledge(SqliteConnection db, SqliteTransaction transaction, KnowledgeData knowledge)
    {
        Execute(db, transaction, """
            DELETE FROM review_records;
            DELETE FROM mastery_records;
            DELETE FROM inheritance_allowlists;
            DELETE FROM inheritance_rules;
            DELETE FROM sync_groups;
            DELETE FROM aliases;
            DELETE FROM topics;
            DELETE FROM tracks;
            """);

        var json = CabyJsonContext.Default;
        var metadata = new KnowledgeMetadata(
            knowledge.Learner, knowledge.TeachingLanguage, knowledge.KeepsEnglishTerms, knowledge.InheritancePolicy,
            knowledge.SyncEnabled, knowledge.Catalog.Version, knowledge.Catalog.Concepts, knowledge.Catalog.DefaultSyncConceptIds);

        Execute(db, transaction, """
            INSERT INTO learner_profile(id, payload) VALUES (1, $payload)
            ON CONFLICT(id) DO UPDATE SET payload = excluded.payload
            """, ("$payload", Payload(metadata, json.KnowledgeMetadata)));

        foreach (var track in knowledge.Catalog.Tracks)
            Execute(db, transaction, "INSERT INTO tracks(id, payload) VALUES ($id, $payload)",
                ("$id", track.Id), ("$payload", Payload(track, json.Track)));
        foreach (var topic in knowledge.Catalog.Topics)
        {
            Execute(db, transaction, """
                INSERT INTO topics(id, track_id, parent_id, payload) VALUES ($id, $track, $parent, $payload)
                """, ("$id", topic.Id), ("$track", topic.TrackId), ("$parent", topic.ParentId), ("$payload", Payload(topic, json.Topic)));
            foreach (string alias in topic.Aliases.Distinct(StringComparer.Ordinal))
                Execute(db, transaction, "INSERT INTO aliases(topic_id, value) VALUES ($id, $value)",
                    ("$id", topic.Id), ("$value", alias));
        }
        foreach (var rule in knowledge.Catalog.InheritanceRules)
        {
            Execute(db, transaction, """
                INSERT INTO inheritance_rules(source, target, payload) VALUES ($source, $target, $payload)
                """, ("$source", rule.SourceTrackId), ("$target", rule.TargetTrackId), ("$payload", Payload(rule, json.InheritanceRule)));
            foreach (string concept in rule.AllowedConceptIds)
                Execute(db, transaction, """
                    INSERT INTO inheritance_allowlists(source, target, concept_id) VALUES ($source, $target, $concept)
                    """, ("$source", rule.SourceTrackId), ("$target", rule.TargetTrackId), ("$concept", concept));
        }
        foreach (var group in knowledge.SyncGroups)
            Execute(db, transaction, "INSERT INTO sync_groups(payload) VALUES ($payload)",
                ("$payload", Payload(group, json.ConceptSyncGroup)));
        foreach (var record in knowledge.Mastery)
            WriteMastery(db, transaction, record);
        foreach (var review in knowledge.Reviews)
            WriteReview(db, transaction, review);
    }

    private static void WriteMastery(SqliteConnection db, SqliteTransaction transaction, MasteryRecord record) =>
        Execute(db, transaction, """
            INSERT INTO mastery_records(topic_id, payload) VALUES ($id, $payload)
            ON CONFLICT(topic_id) DO UPDATE SET payload = excluded.payload
            """, ("$id", record.TopicId), ("$payload", Payload(record, CabyJsonContext.Default.MasteryRecord)));

    private static void WriteReview(SqliteConnection db, SqliteTransaction? transaction, ReviewRecord review) =>
        Execute(db, transaction, """
            INSERT INTO review_records(id, topic_id, reviewed_at, payload) VALUES ($id, $topic, $reviewed, $payload)
            """, ("$id", review.Id.ToString("D")), ("$topic", review.TopicId), ("$reviewed", review.ReviewedAt.UtcTicks),
            ("$payload", Payload(review, CabyJsonContext.Default.ReviewRecord)));

    private static T[] ReadRows<T>(SqliteConnection db, SqliteTransaction? transaction, JsonTypeInfo<T> type, string sql,
        params (string Name, object? Value)[] parameters) where T : class
    {
        using var command = Command(db, transaction, sql, parameters);
        using var reader = command.ExecuteReader();
        var rows = new List<T>();
        while (reader.Read())
            rows.Add(JsonSerializer.Deserialize((byte[])reader.GetValue(0), type)
                ?? throw new DataStoreException("数据库记录格式无效。"));
        return rows.ToArray();
    }

    private static byte[] Payload<T>(T value, JsonTypeInfo<T> type) => JsonSerializer.SerializeToUtf8Bytes(value, type);

    private static void Execute(SqliteConnection db, SqliteTransaction? transaction, string sql,
        params (string Name, object? Value)[] parameters)
    {
        using var command = Command(db, transaction, sql, parameters);
        command.ExecuteNonQuery();
    }

    private static SqliteCommand Command(SqliteConnection db, SqliteTransaction? transaction, string sql,
        params (string Name, object? Value)[] parameters)
    {
        var command = db.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = sql;
        foreach (var (name, value) in parameters)
            command.Parameters.AddWithValue(name, value ?? DBNull.Value);
        return command;
    }

    private const string InitialSchema = """
        CREATE TABLE learner_profile (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL);
        CREATE TABLE api_profiles (id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL);
        CREATE TABLE tracks (id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL);
        CREATE TABLE topics (
            id TEXT PRIMARY KEY NOT NULL, track_id TEXT NOT NULL REFERENCES tracks(id),
            parent_id TEXT REFERENCES topics(id) DEFERRABLE INITIALLY DEFERRED, payload BLOB NOT NULL
        );
        CREATE TABLE aliases (
            topic_id TEXT NOT NULL REFERENCES topics(id), value TEXT NOT NULL, PRIMARY KEY(topic_id, value)
        );
        CREATE TABLE mastery_records (topic_id TEXT PRIMARY KEY NOT NULL REFERENCES topics(id), payload BLOB NOT NULL);
        CREATE TABLE inheritance_rules (
            source TEXT NOT NULL REFERENCES tracks(id), target TEXT NOT NULL REFERENCES tracks(id),
            payload BLOB NOT NULL, PRIMARY KEY(source, target)
        );
        CREATE TABLE inheritance_allowlists (
            source TEXT NOT NULL, target TEXT NOT NULL, concept_id TEXT NOT NULL, PRIMARY KEY(source, target, concept_id),
            FOREIGN KEY (source, target) REFERENCES inheritance_rules(source, target)
        );
        CREATE TABLE sync_groups (payload BLOB NOT NULL);
        CREATE TABLE review_records (
            id TEXT PRIMARY KEY NOT NULL, topic_id TEXT NOT NULL REFERENCES topics(id),
            reviewed_at INTEGER NOT NULL, payload BLOB NOT NULL
        );
        CREATE TABLE explanation_history (id TEXT PRIMARY KEY NOT NULL, created_at INTEGER NOT NULL, payload BLOB NOT NULL);
        CREATE TABLE explanation_cache (
            key BLOB PRIMARY KEY NOT NULL, last_used_at INTEGER NOT NULL, expires_at INTEGER NOT NULL, payload BLOB NOT NULL
        );
        """;
}

internal sealed record KnowledgeMetadata(
    LearnerProfile Learner,
    string TeachingLanguage,
    bool KeepsEnglishTerms,
    InheritancePolicy InheritancePolicy,
    bool SyncEnabled,
    int CatalogVersion,
    AgnosticConcept[] Concepts,
    string[] DefaultSyncConceptIds);
