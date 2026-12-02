using System.Net;
using System.Text;
using System.Text.Json;
using CabyCore.Domain;
using CabyCore.Models;
using CabyCore.Network;
using CabyCore.Persistence;
using Microsoft.Data.Sqlite;
using Xunit;

namespace CabyCore.Tests;

public sealed class ExplanationSessionTests : IDisposable
{
    private const string Source = "  print(value)\n";
    private const string Overview = "<<<OVERVIEW>>>\n打印变量。\n";
    private const string Syntax = """
        <<<SYNTAX>>>
        <<<LESSON>>>
        {"topic_id":"t0","depth":"full","source_refs":[{"quote":"print"}]}
        <<<BODY>>>
        调用函数。
        <<<END_LESSON>>>
        <<<TOPICS>>>
        {"matched_ids":["t0"],"discovered":[]}

        """;
    private const string End = "<<<END>>>\n";
    private readonly string directory = Path.Combine(AppContext.BaseDirectory, "caby-session-test-" + Guid.NewGuid().ToString("N"));

    [Theory]
    [InlineData("import torch", "python", "python", true)]
    [InlineData("int value = 1;", "cpp", "c-cpp", false)]
    [InlineData("git status", "git", "git", false)]
    [InlineData("echo hello", "shell", "shell", false)]
    public void PromptUsesOnlyDetectedTracksAndFrameworkDisplayNames(
        string source, string languageHint, string trackId, bool usesPyTorch)
    {
        var tracks = new Track[]
        {
            new(trackId, "当前语言"), new("pytorch", "PyTorch") { Kind = TrackKind.Framework },
            new("transformers", "Transformers") { Kind = TrackKind.Framework }
        };
        var knowledge = new KnowledgeData
        {
            Catalog = new Curriculum
            {
                Tracks = tracks,
                Topics = tracks.Select(track => new Topic($"{track.Id}-topic", track.Id, track.Name)).ToArray()
            },
            Learner = new LearnerProfile { EnabledFrameworkIds = ["transformers"] }
        };
        var session = new ExplanationSession(new SourceSnapshot(source, CaptureSourceKind.Manual),
            SnippetDetector.Detect(source, languageHint: languageHint), knowledge);

        var prompt = session.BuildPrompt(TeachingPartition.Syntax.Sections());
        using var json = JsonDocument.Parse(prompt.User.Split('\n')[4]);
        Assert.Equal<string>(usesPyTorch ? ["PyTorch"] : [],
            json.RootElement.GetProperty("frameworks").EnumerateArray().Select(value => value.GetString()!));
        Assert.Equal<string>(usesPyTorch ? [$"{trackId}-topic", "pytorch-topic"] : [$"{trackId}-topic"],
            json.RootElement.GetProperty("catalog").EnumerateArray().Select(value => value.GetProperty("id").GetString()!));
    }

    [Fact]
    public void KeepsAllUnlearnedLessonsAndExpandsMasteredWithoutABudget()
    {
        var knowledge = Knowledge(new("t7", MasteryState.Understood), new("t8", MasteryState.DirectMastered));
        var session = Session(knowledge);
        var result = Lessons("t8", "t7", "t6", "t5", "t4", "t3", "t2", "t1", "t0");

        Assert.Equal(TeachingDepth.Skip, session.TeachingDepthFor("t8"));
        Assert.Equal(TeachingFamiliarity.Understood, session.TeachingFamiliarityFor("t7"));
        Assert.Equal(["t6", "t5", "t4", "t3", "t2", "t1", "t0"],
            session.ApplyLessonBudget(result).Lessons.Select(lesson => lesson.TopicId));

        var forced = session.BuildPrompt(TeachingPartition.Syntax.Sections(),
            forceExplainTopicIds: result.Lessons.Select(lesson => lesson.TopicId));
        var expanded = session.ApplyLessonBudget(result, forced);
        Assert.Equal(9, expanded.Lessons.Length);
        Assert.All(expanded.Lessons, lesson => Assert.Equal(TeachingDepth.Full, lesson.Depth));
        Assert.Equal(TeachingDepth.Skip, session.TeachingDepthFor("t8"));
    }

    [Fact]
    public void GivesRemainingSlotsToUnderstoodThenFamiliarInModelOrder()
    {
        var session = Session(Knowledge(
            new("t1", MasteryState.Familiar), new("t2", MasteryState.Familiar),
            new("t3", MasteryState.Understood), new("t4", MasteryState.Understood),
            new("t5", MasteryState.Understood), new("t6", MasteryState.Understood), new("t7", MasteryState.DirectMastered)));
        var result = session.ApplyLessonBudget(Lessons("t2", "t1", "t3", "t7", "t4", "t5", "t6", "t0"));

        Assert.Equal(["t2", "t3", "t4", "t5", "t6", "t0"], result.Lessons.Select(lesson => lesson.TopicId));
        Assert.Equal(TeachingDepth.Brief, result.Lessons[0].Depth);
        Assert.All(result.Lessons.Skip(1), lesson => Assert.Equal(TeachingDepth.Full, lesson.Depth));
    }

    [Fact]
    public async Task SwitchesModesByRequestingOnlyMissingPartitionsAndHonorsBypass()
    {
        var knowledge = Knowledge();
        var store = new DataStore(directory, knowledge.Catalog);
        var profile = Profile();
        var updates = new List<TeachingRequestUpdate>();
        var requested = new List<string[]>();
        using var client = Client(async (request, token) =>
        {
            var sections = await ReadSections(request, token);
            requested.Add(sections);
            return Sse(sections.Contains("OVERVIEW") ? Overview + End : Syntax + End);
        });

        var logic = await Session(knowledge).FulfillAsync(new TeachingRequestKind.Teaching([TeachingPartition.Overview]),
            client, profile, null, store, updates.Add);
        Assert.Equal(TeachingStatus.Structured, logic.Result.Status);
        Assert.Contains(updates, update => update is TeachingRequestUpdate.Preview);
        Assert.Contains(updates, update => update is TeachingRequestUpdate.Committed(TeachingPartition.Overview, _));

        updates.Clear();
        var session = Session(knowledge);
        var both = await session.FulfillAsync(new TeachingRequestKind.Teaching([TeachingPartition.Overview, TeachingPartition.Syntax]),
            client, profile, null, store, updates.Add);
        Assert.Equal(TeachingStatus.Structured, both.Result.Status);
        Assert.Equal(logic.Result.Overview, both.Result.Overview);
        Assert.Single(both.Result.Lessons);
        Assert.IsType<TeachingRequestUpdate.Cached>(updates[0]);
        Assert.IsType<TeachingRequestUpdate.Committed>(updates[^1]);

        var onlySyntax = new TeachingRequestKind.Teaching([TeachingPartition.Syntax]);
        var syntax = await Session(knowledge).FulfillAsync(onlySyntax, client, profile, null, store);
        Assert.Empty(syntax.Result.Overview);
        Assert.Single(syntax.Result.Lessons);
        Assert.Equal(2, requested.Count);

        await session.FulfillAsync(onlySyntax with { BypassCache = true }, client, profile, null, store);
        Assert.Collection(requested,
            sections => Assert.Equal(["OVERVIEW"], sections),
            sections => Assert.Equal(["SYNTAX", "TOPICS"], sections),
            sections => Assert.Equal(["SYNTAX", "TOPICS"], sections));
    }

    [Fact]
    public async Task UsesSessionSnapshotAndMissesOnStateProfileEffortOrLanguageChanges()
    {
        var knowledge = Knowledge();
        var profile = Profile();
        var store = new DataStore(directory, knowledge.Catalog);
        var original = Session(knowledge);
        int requests = 0;
        using var client = Client((_, _) =>
        {
            requests++;
            return Task.FromResult(Sse(Overview + End));
        });
        var logic = new TeachingRequestKind.Teaching([TeachingPartition.Overview]);
        var oldKey = original.BuildCacheKey(TeachingPartition.Overview, profile);
        await original.FulfillAsync(logic, client, profile, null, store);
        Assert.Equal(StructuredStreamParser.Version, oldKey.ProtocolVersion);

        knowledge.Mastery = [new("t0", MasteryState.Familiar)];
        Assert.Equal(TeachingFamiliarity.Unlearned, original.TeachingFamiliarityFor("t0"));
        Assert.Equal(oldKey, original.BuildCacheKey(TeachingPartition.Overview, profile));
        await Session(knowledge).FulfillAsync(logic, client, profile, null, store);
        await original.FulfillAsync(logic, client, profile with { Id = Guid.NewGuid() }, null, store);
        await original.FulfillAsync(logic, client, profile with { ThinkingEffort = ThinkingEffort.Medium }, null, store);
        knowledge.Mastery = [];
        knowledge.TeachingLanguage = "English";
        await Session(knowledge).FulfillAsync(logic, client, profile, null, store);

        Assert.Equal(5, requests);
        Assert.Equal(Source, original.Source.Text);
    }

    [Fact]
    public async Task FollowUpAndExpansionUseIndependentCacheKeys()
    {
        var knowledge = Knowledge(new MasteryRecord("t0", MasteryState.DirectMastered));
        var store = new DataStore(directory, knowledge.Catalog);
        var profile = Profile();
        var requested = new List<string[]>();
        using var client = Client(async (request, token) =>
        {
            var sections = await ReadSections(request, token);
            requested.Add(sections);
            return Sse(sections.Contains("FOLLOWUP") ? "<<<FOLLOWUP>>>\n传入参数。\n" + End : Syntax + End);
        });

        var session = Session(knowledge);
        var syntax = await session.FulfillAsync(new TeachingRequestKind.Teaching([TeachingPartition.Syntax]),
            client, profile, null, store);
        Assert.Empty(syntax.Result.Lessons);
        var expand = new TeachingRequestKind.Expand("t0");
        var expanded = await session.FulfillAsync(expand, client, profile, null, store);
        Assert.Equal(TeachingDepth.Full, Assert.Single(expanded.Result.Lessons).Depth);
        await Session(knowledge).FulfillAsync(expand, client, profile, null, store);
        var followUp = new TeachingRequestKind.FollowUp(new TeachingFollowUp("如何传参？"));
        var answer = await session.FulfillAsync(followUp, client, profile, null, store);
        Assert.Contains("传入参数", answer.Result.FollowUp);
        await Session(knowledge).FulfillAsync(followUp, client, profile, null, store);
        Assert.Collection(requested,
            sections => Assert.Equal(["SYNTAX", "TOPICS"], sections),
            sections => Assert.Equal(["SYNTAX", "TOPICS"], sections),
            sections => Assert.Equal(["FOLLOWUP"], sections));
    }

    [Fact]
    public async Task InterruptedStreamKeepsCommittedOverviewAndNeverWritesPartialCache()
    {
        var knowledge = Knowledge();
        var session = Session(knowledge);
        var store = new DataStore(directory, knowledge.Catalog);
        var profile = Profile();
        var updates = new List<TeachingRequestUpdate>();
        using var client = Client((_, _) => Task.FromResult(Sse(Overview + """
            <<<SYNTAX>>>
            <<<LESSON>>>
            {"topic_id":"t0","depth":"full","source_refs":[]}
            <<<BODY>>>
            未写完
            """, complete: false)));

        var outcome = await session.FulfillAsync(
            new TeachingRequestKind.Teaching([TeachingPartition.Overview, TeachingPartition.Syntax]),
            client, profile, null, store, updates.Add);
        Assert.Equal(LlmErrorKind.Truncated, outcome.Error?.Kind);
        Assert.Equal(TeachingStatus.Partial, outcome.Result.Status);
        Assert.Contains("打印变量", outcome.Result.Overview);
        Assert.Empty(outcome.Result.Lessons);
        var commit = Assert.Single(updates.OfType<TeachingRequestUpdate.Committed>());
        Assert.Equal(TeachingPartition.Overview, commit.Partition);
        Assert.Null(store.CachedResult(session.BuildCacheKey(TeachingPartition.Overview, profile)));
    }

    [Fact]
    public async Task CancellationStopsPreviewAndPreventsCacheWrites()
    {
        var knowledge = Knowledge();
        var session = Session(knowledge);
        var store = new DataStore(directory, knowledge.Catalog);
        var profile = Profile();
        using var caller = new CancellationTokenSource();
        using var client = Client((_, _) => Task.FromResult(Sse(Overview + End)));
        var seen = new List<TeachingRequestUpdate>();

        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => session.FulfillAsync(
            new TeachingRequestKind.Teaching([TeachingPartition.Overview]), client, profile, null, store, update =>
            {
                seen.Add(update);
                caller.Cancel();
            }, ct: caller.Token));

        Assert.IsType<TeachingRequestUpdate.Preview>(Assert.Single(seen));
        Assert.Null(store.CachedResult(session.BuildCacheKey(TeachingPartition.Overview, profile)));
    }

    [Fact]
    public async Task ConcurrentModeSwitchReusesInFlightPartitionAndCanCancelAWaiter()
    {
        var session = Session(Knowledge());
        var profile = Profile();
        var reached = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        int requests = 0;
        using var client = Client(async (request, token) =>
        {
            var sections = await ReadSections(request, token);
            Interlocked.Increment(ref requests);
            if (sections.Contains("OVERVIEW"))
            {
                reached.SetResult();
                await release.Task.WaitAsync(token);
                return Sse(Overview + End);
            }
            Assert.Equal(["SYNTAX", "TOPICS"], sections);
            return Sse(Syntax + End);
        });
        var logic = new TeachingRequestKind.Teaching([TeachingPartition.Overview]);
        var both = new TeachingRequestKind.Teaching([TeachingPartition.Overview, TeachingPartition.Syntax]);
        var first = session.FulfillAsync(logic, client, profile, null, cacheEnabled: false);
        await reached.Task.WaitAsync(TimeSpan.FromSeconds(5));
        var next = session.FulfillAsync(both, client, profile, null, cacheEnabled: false);
        using var caller = new CancellationTokenSource();
        var canceled = session.FulfillAsync(logic, client, profile, null, ct: caller.Token);
        caller.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => canceled);
        Assert.Equal(1, Volatile.Read(ref requests));
        release.SetResult();
        await first;
        Assert.Equal(TeachingStatus.Structured, (await next).Result.Status);
        Assert.Equal(2, requests);
    }

    [Fact]
    public async Task CacheFailuresAreReportedWithoutLosingTeachingResult()
    {
        var knowledge = Knowledge();
        var store = new DataStore(directory, knowledge.Catalog);
        using (var database = new SqliteConnection(new SqliteConnectionStringBuilder
        {
            DataSource = store.DatabasePath, Pooling = false
        }.ToString()))
        {
            database.Open();
            using var command = database.CreateCommand();
            command.CommandText = "ALTER TABLE explanation_cache RENAME TO unavailable_cache";
            command.ExecuteNonQuery();
        }
        using var client = Client((_, _) => Task.FromResult(Sse(Overview + End)));
        var updates = new List<TeachingRequestUpdate>();

        var outcome = await Session(knowledge).FulfillAsync(new TeachingRequestKind.Teaching([TeachingPartition.Overview]),
            client, Profile(), null, store, updates.Add);
        Assert.Equal(TeachingStatus.Structured, outcome.Result.Status);
        Assert.Null(outcome.Error);
        Assert.Equal(2, updates.OfType<TeachingRequestUpdate.CacheMessage>().Count());
    }

    private static ExplanationSession Session(KnowledgeData knowledge) =>
        new(new SourceSnapshot(Source, CaptureSourceKind.Manual), SnippetDetector.Detect(Source, languageHint: "python"), knowledge);

    private static KnowledgeData Knowledge(params MasteryRecord[] mastery) => new()
    {
        Catalog = new Curriculum
        {
            Tracks = [new Track("python", "Python")],
            Topics = Enumerable.Range(0, 9).Select(index => new Topic($"t{index}", "python", $"语法 {index}")).ToArray()
        },
        Mastery = mastery
    };

    private static TeachingResult Lessons(params string[] ids) => new()
    {
        Lessons = ids.Select(id => new Lesson { TopicId = id, Depth = TeachingDepth.Brief }).ToArray()
    };

    private static ApiProfile Profile() =>
        new() { BaseUrl = "http://localhost:11434/v1", ModelId = "test-model", RequiresKey = false };

    private static async Task<string[]> ReadSections(HttpRequestMessage request, CancellationToken token)
    {
        using var json = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
        var prompt = json.RootElement.GetProperty("messages")[1].GetProperty("content").GetString()!;
        using var lesson = JsonDocument.Parse(prompt.Split('\n')[4]);
        return lesson.RootElement.GetProperty("requested_sections").EnumerateArray().Select(value => value.GetString()!).ToArray();
    }

    private static HttpResponseMessage Sse(string text, bool complete = true) => new(HttpStatusCode.OK)
    {
        Content = new StringContent(
            "data: {\"choices\":[{\"delta\":{\"content\":\"" + JsonEncodedText.Encode(text) + "\"}}]}\n\n"
            + (complete ? "data: [DONE]\n\n" : ""), Encoding.UTF8, "text/event-stream")
    };

    private static LlmClient Client(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> respond) =>
        new(new Handler(respond));

    private sealed class Handler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            respond(request, cancellationToken);
    }

    public void Dispose()
    {
        if (Directory.Exists(directory))
            Directory.Delete(directory, recursive: true);
    }
}
