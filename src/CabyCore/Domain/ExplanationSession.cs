using System.Collections.Frozen;
using System.Text.Json;
using CabyCore.Models;
using CabyCore.Network;
using CabyCore.Persistence;
using Microsoft.Data.Sqlite;

namespace CabyCore.Domain;

public abstract record TeachingRequestKind
{
    public sealed record Teaching(TeachingPartition[] Partitions, bool BypassCache = false) : TeachingRequestKind;
    public sealed record FollowUp(TeachingFollowUp Request) : TeachingRequestKind;
    public sealed record Expand(string TopicId) : TeachingRequestKind;
}

public abstract record TeachingRequestUpdate
{
    public sealed record Cached(TeachingPartition Partition, TeachingResult Result) : TeachingRequestUpdate;
    public sealed record Preview(TeachingStreamEvent Event) : TeachingRequestUpdate;
    public sealed record Committed(TeachingPartition Partition, TeachingResult Result) : TeachingRequestUpdate;
    public sealed record CacheMessage(string Message) : TeachingRequestUpdate;
}

public sealed record TeachingRequestOutcome(TeachingResult Result, LlmClientException? Error = null);

public sealed class ExplanationSession
{
    private readonly SourceSnapshot source;
    private readonly DetectedSnippet detected;
    private readonly Curriculum catalog;
    private readonly PromptLearner learner;
    private readonly string[] frameworks;
    private readonly PromptTopic[] topics;
    private readonly CancellationTokenSource lifetime = new();
    private readonly SemaphoreSlim requestGate = new(1);
    private readonly Dictionary<TeachingPartition, (TeachingCacheKey Key, TeachingResult Result)> completed = [];

    public Guid SessionId { get; } = Guid.NewGuid();
    public SourceSnapshot Source => source with { };
    public DetectedSnippet Detected => detected with { FrameworkTrackIds = [.. detected.FrameworkTrackIds] };
    public PromptContext? Context { get; }
    public Curriculum Catalog => CopyCatalog(catalog);
    public PromptLearner Learner => learner with { Tags = [.. learner.Tags], PrimaryLanguages = [.. learner.PrimaryLanguages] };
    public IReadOnlyDictionary<string, TeachingFamiliarity> FamiliarityByTopicId { get; }
    public string TeachingLanguage { get; }
    public bool RetainEnglishTerms { get; }
    public InheritancePolicy InheritancePolicy { get; }

    public ExplanationSession(SourceSnapshot source, DetectedSnippet detected, KnowledgeData knowledge, PromptContext? context = null)
    {
        this.source = source with { };
        this.detected = detected with { FrameworkTrackIds = [.. detected.FrameworkTrackIds] };
        Context = context;
        catalog = CopyCatalog(knowledge.Catalog);
        TeachingLanguage = knowledge.TeachingLanguage;
        RetainEnglishTerms = knowledge.KeepsEnglishTerms;
        InheritancePolicy = knowledge.InheritancePolicy;
        FamiliarityByTopicId = knowledge.CreateResolver().Resolve().ToFrozenDictionary(
            pair => pair.Key, pair => pair.Value.Familiarity(InheritancePolicy), StringComparer.Ordinal);
        learner = new PromptLearner
        {
            Role = knowledge.Learner.Role,
            Tags = [.. knowledge.Learner.Tags],
            PrimaryLanguages = knowledge.Learner.PrimaryTrackIds
                .Select(id => catalog.Tracks.FirstOrDefault(track => track.Id == id)?.Name ?? id).ToArray()
        };

        var tracks = this.detected.FrameworkTrackIds.ToHashSet(StringComparer.Ordinal);
        frameworks = catalog.Tracks.Where(track => tracks.Contains(track.Id)).Select(track => track.Name).ToArray();
        tracks.Add(this.detected.TrackId);
        topics = catalog.Topics.Where(topic => tracks.Contains(topic.TrackId))
            .Select(topic => new PromptTopic(topic, TeachingFamiliarityFor(topic.Id))).ToArray();
    }

    public void Cancel() => lifetime.Cancel();

    public TeachingFamiliarity TeachingFamiliarityFor(string topicId) => FamiliarityByTopicId.GetValueOrDefault(topicId);

    public TeachingDepth TeachingDepthFor(string topicId) => ResolvedMastery.DepthFor(TeachingFamiliarityFor(topicId));

    public TeachingPrompt BuildPrompt(IEnumerable<TeachingSection> sections, TeachingFollowUp? followUp = null,
        IEnumerable<string>? forceExplainTopicIds = null) =>
        PromptBuilder.Build(new PromptInput(source.Text, sections.ToArray())
        {
            Language = detected.LanguageLabel, Frameworks = frameworks, AuthorizedContext = Context,
            Learner = learner, Topics = topics, TeachingLanguage = TeachingLanguage, RetainEnglishTerms = RetainEnglishTerms,
            FollowUp = followUp, ForceExplainTopicIds = forceExplainTopicIds?.ToArray() ?? []
        });

    public TeachingCacheKey BuildCacheKey(TeachingPartition partition, ApiProfile profile, TeachingFollowUp? followUp = null,
        IEnumerable<string>? forceExplainTopicIds = null) =>
        new(partition, BuildPrompt(partition.Sections(), followUp, forceExplainTopicIds), catalog.Version, InheritancePolicy, profile);

    public TeachingResult ApplyLessonBudget(TeachingResult result, TeachingPrompt? prompt = null)
    {
        if (result.Lessons.Length == 0)
            return result;
        prompt ??= BuildPrompt(TeachingPartition.Syntax.Sections());
        return result with { Lessons = prompt.LimitLessons(result.Lessons, result.Topics) };
    }

    public async Task<TeachingRequestOutcome> FulfillAsync(TeachingRequestKind request, LlmClient client,
        ApiProfile profile, string? apiKey, DataStore? cache = null, Action<TeachingRequestUpdate>? update = null,
        bool cacheEnabled = true, CancellationToken ct = default)
    {
        using var requestLifetime = CancellationTokenSource.CreateLinkedTokenSource(ct, lifetime.Token);
        var token = requestLifetime.Token;
        token.ThrowIfCancellationRequested();
        (TeachingPartition[], TeachingFollowUp?, string[], bool) options = request switch
        {
            TeachingRequestKind.Teaching(var partitions, var bypassCache) => (partitions, null, [], bypassCache),
            TeachingRequestKind.FollowUp(var question) => ([TeachingPartition.FollowUp], question, [], false),
            TeachingRequestKind.Expand(var id) => ([TeachingPartition.Syntax], null, [id], false),
            _ => throw new ArgumentOutOfRangeException(nameof(request))
        };
        var (requestedPartitions, followUp, force, bypass) = options;
        var partitionsToLoad = requestedPartitions.Distinct().Order().ToArray();
        bool teaching = request is TeachingRequestKind.Teaching;
        if (partitionsToLoad.Length == 0 || (teaching && partitionsToLoad.Contains(TeachingPartition.FollowUp)))
            throw new ArgumentException("教学请求的分区组合无效。", nameof(request));
        var profileSnapshot = profile with { };
        var keys = partitionsToLoad.ToDictionary(partition => partition,
            partition => BuildCacheKey(partition, profileSnapshot, followUp, force));

        await requestGate.WaitAsync(token).ConfigureAwait(false);
        try
        {
            var cached = new TeachingResult { Status = TeachingStatus.Invalid };
            var missing = new List<TeachingPartition>();
            foreach (var partition in partitionsToLoad)
            {
                token.ThrowIfCancellationRequested();
                TeachingResult? found = null;
                if (!bypass && teaching && completed.TryGetValue(partition, out var previous) && previous.Key == keys[partition])
                    found = previous.Result;
                else if (!bypass && cacheEnabled && cache is not null)
                {
                    try
                    {
                        found = cache.CachedResult(keys[partition]);
                    }
                    catch (Exception error) when (IsCacheError(error))
                    {
                        Report(new TeachingRequestUpdate.CacheMessage("无法读取教学缓存，本次会重新生成。"));
                    }
                }

                if (found?.Partition(partition) is not { } usable)
                    missing.Add(partition);
                else
                {
                    if (teaching)
                        completed[partition] = (keys[partition], usable);
                    cached = cached.Merge(usable);
                    Report(new TeachingRequestUpdate.Cached(partition, usable));
                }
            }
            token.ThrowIfCancellationRequested();
            if (missing.Count == 0)
                return new TeachingRequestOutcome(cached);

            var prompt = BuildPrompt(missing.SelectMany(partition => partition.Sections()), followUp, force);
            var parser = new StructuredStreamParser(prompt, source.Text);
            var committed = new HashSet<TeachingPartition>();
            bool providerCompleted = false;
            LlmClientException? failure = null;
            try
            {
                await foreach (var item in client.StreamAsync(profileSnapshot, apiKey, prompt, token).ConfigureAwait(false))
                {
                    token.ThrowIfCancellationRequested();
                    if (item is LlmEvent.Completed)
                    {
                        providerCompleted = true;
                        break;
                    }

                    Publish(parser.Feed(((LlmEvent.TextDelta)item).Text));
                    if (parser.ExceededLimit)
                    {
                        failure = new LlmClientException(LlmErrorKind.ResponseTooLarge);
                        break;
                    }
                }
            }
            catch (LlmClientException error)
            {
                failure = error;
            }

            token.ThrowIfCancellationRequested();
            var streamed = ApplyLessonBudget(parser.Finish(providerCompleted, out var finalEvents), prompt);
            Publish(finalEvents, streamed);
            if (streamed.Status == TeachingStatus.Structured)
            {
                foreach (var partition in missing)
                {
                    token.ThrowIfCancellationRequested();
                    if (teaching && streamed.Partition(partition) is { } result)
                        completed[partition] = (keys[partition], result);
                    if (!cacheEnabled || cache is null)
                        continue;
                    try
                    {
                        cache.CacheResult(streamed, keys[partition]);
                    }
                    catch (Exception error) when (IsCacheError(error))
                    {
                        Report(new TeachingRequestUpdate.CacheMessage("教学结果已生成，但无法写入缓存。"));
                    }
                }
            }

            token.ThrowIfCancellationRequested();
            var outcome = cached.Merge(streamed) with
            {
                Status = streamed.Status == TeachingStatus.Invalid && cached.Status == TeachingStatus.Structured
                    ? TeachingStatus.Partial : streamed.Status,
                MarkdownFallback = streamed.MarkdownFallback
            };
            return new TeachingRequestOutcome(outcome, failure);

            void Publish(IReadOnlyList<TeachingStreamEvent> events, TeachingResult? snapshot = null)
            {
                foreach (var streamEvent in events)
                {
                    Report(new TeachingRequestUpdate.Preview(streamEvent));
                    if (streamEvent is not TeachingStreamEvent.SectionCompleted(var section))
                        continue;

                    foreach (var partition in missing)
                    {
                        if (partition.Sections()[^1] != section || committed.Contains(partition))
                            continue;
                        snapshot ??= ApplyLessonBudget(parser.Snapshot(), prompt);
                        if ((snapshot with { Status = TeachingStatus.Structured }).Partition(partition) is { } result)
                        {
                            committed.Add(partition);
                            Report(new TeachingRequestUpdate.Committed(partition, result with { Status = TeachingStatus.Partial }));
                        }
                    }
                }
            }
        }
        finally
        {
            requestGate.Release();
        }

        void Report(TeachingRequestUpdate item)
        {
            token.ThrowIfCancellationRequested();
            update?.Invoke(item);
        }
    }

    private static bool IsCacheError(Exception error) =>
        error is DataStoreException or SqliteException or JsonException or IOException or UnauthorizedAccessException;

    private static Curriculum CopyCatalog(Curriculum source) => source with
    {
        Tracks = source.Tracks.Select(track => track with { Aliases = [.. track.Aliases] }).ToArray(),
        Topics = source.Topics.Select(topic => topic with { Aliases = [.. topic.Aliases] }).ToArray(),
        Concepts = [.. source.Concepts],
        InheritanceRules = source.InheritanceRules.Select(rule => rule with { AllowedConceptIds = [.. rule.AllowedConceptIds] }).ToArray(),
        DefaultSyncConceptIds = [.. source.DefaultSyncConceptIds]
    };
}
