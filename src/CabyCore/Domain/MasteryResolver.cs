using System.Text.Json.Serialization;
using CabyCore.Models;

namespace CabyCore.Domain;

[JsonConverter(typeof(CamelCaseEnumConverter<InheritancePolicy>))]
public enum InheritancePolicy { SkipAll, BriefSyntax }
[JsonConverter(typeof(CamelCaseEnumConverter<TeachingDepth>))]
public enum TeachingDepth { Full, Brief, Skip }
[JsonConverter(typeof(CamelCaseEnumConverter<TeachingFamiliarity>))]
public enum TeachingFamiliarity { Unlearned, Understood, Familiar, Mastered }
[JsonConverter(typeof(CamelCaseEnumConverter<MasteryState>))]
public enum MasteryState { Understood, Familiar, DirectMastered, OverrideUnmastered }

public sealed record MasteryRecord([property: JsonPropertyName("topicID")] string TopicId, MasteryState State)
{
    public static MasteryState? AfterClick(MasteryState clicked, MasteryState? current, bool hasAutomaticMastery = false) =>
        clicked != current ? clicked : clicked switch
        {
            MasteryState.DirectMastered => MasteryState.Familiar,
            MasteryState.Familiar => MasteryState.Understood,
            MasteryState.Understood => hasAutomaticMastery ? MasteryState.OverrideUnmastered : null,
            _ => clicked
        };
}

public sealed record ConceptSyncGroup(
    [property: JsonPropertyName("conceptID")] string ConceptId,
    [property: JsonPropertyName("trackIDs")] string[] TrackIds);

[JsonConverter(typeof(CamelCaseEnumConverter<ResolvedMasteryState>))]
public enum ResolvedMasteryState { Unknown, OverrideUnmastered, Understood, Familiar, DirectMastered, Synchronized, Inherited }
[JsonConverter(typeof(CamelCaseEnumConverter<MasterySourceKind>))]
public enum MasterySourceKind { Direct, Synchronized, Inherited }

public sealed record ResolvedMastery(ResolvedMasteryState State, ResolvedMastery.Source[] Sources, bool HasIdenticalSyntax)
{
    public sealed record Source(MasterySourceKind Kind, string[] TopicIds);

    public TeachingFamiliarity Familiarity(InheritancePolicy policy = InheritancePolicy.BriefSyntax) => State switch
    {
        ResolvedMasteryState.Understood => TeachingFamiliarity.Understood,
        ResolvedMasteryState.Familiar => TeachingFamiliarity.Familiar,
        ResolvedMasteryState.DirectMastered => TeachingFamiliarity.Mastered,
        ResolvedMasteryState.Inherited or ResolvedMasteryState.Synchronized =>
            policy == InheritancePolicy.SkipAll || HasIdenticalSyntax ? TeachingFamiliarity.Mastered : TeachingFamiliarity.Familiar,
        _ => TeachingFamiliarity.Unlearned
    };

    public TeachingDepth Depth(InheritancePolicy policy = InheritancePolicy.BriefSyntax) => DepthFor(Familiarity(policy));

    public MasteryState? SelectedFamiliarity(InheritancePolicy policy = InheritancePolicy.BriefSyntax) => State switch
    {
        ResolvedMasteryState.Understood => MasteryState.Understood,
        ResolvedMasteryState.Familiar => MasteryState.Familiar,
        _ when Depth(policy) == TeachingDepth.Skip => MasteryState.DirectMastered,
        _ => null
    };

    internal static TeachingDepth DepthFor(TeachingFamiliarity familiarity) => familiarity switch
    {
        TeachingFamiliarity.Mastered => TeachingDepth.Skip,
        TeachingFamiliarity.Familiar => TeachingDepth.Brief,
        _ => TeachingDepth.Full
    };
}

public sealed class MasteryRuleException(string message) : Exception(message);

public sealed class MasteryResolver(Curriculum catalog, IEnumerable<MasteryRecord>? records = null,
    IEnumerable<InheritanceRule>? rules = null, IEnumerable<ConceptSyncGroup>? syncGroups = null, bool syncEnabled = false)
{
    private readonly MasteryRecord[] records = records?.ToArray() ?? [];
    private readonly InheritanceRule[] rules = rules?.ToArray() ?? catalog.InheritanceRules;
    private readonly ConceptSyncGroup[] syncGroups = syncGroups?.ToArray() ?? [];
    private readonly HashSet<string> eligibleTracks = catalog.Tracks.Where(track => track.Kind != TrackKind.Framework)
        .Select(track => track.Id).ToHashSet(StringComparer.Ordinal);

    public void Validate()
    {
        var concepts = catalog.Concepts.Select(concept => concept.Id)
            .Concat(catalog.Topics.Select(topic => topic.ConceptId).OfType<string>()).ToHashSet(StringComparer.Ordinal);
        foreach (var rule in rules)
        {
            CheckTrack(rule.SourceTrackId);
            CheckTrack(rule.TargetTrackId);
            foreach (var concept in rule.AllowedConceptIds)
                CheckConcept(concept);
        }
        foreach (var group in syncGroups)
        {
            CheckConcept(group.ConceptId);
            foreach (var track in group.TrackIds)
                CheckTrack(track);
        }

        var enabled = rules.Where(rule => rule.IsEnabled).ToArray();
        if (HasCycle(enabled.Select(rule => (rule.SourceTrackId, rule.TargetTrackId))))
            throw new MasteryRuleException("启用的单向继承规则会形成环路。");
        if (!syncEnabled)
            return;

        var tracksByConcept = catalog.Topics.Where(topic => topic.ConceptId is not null).ToLookup(topic => topic.ConceptId);
        foreach (var conceptGroups in syncGroups.GroupBy(group => group.ConceptId))
        {
            var mapped = tracksByConcept[conceptGroups.Key].Select(topic => topic.TrackId).ToHashSet(StringComparer.Ordinal);
            var representatives = new Dictionary<string, string>(StringComparer.Ordinal);
            string Find(string track)
            {
                while (representatives.TryGetValue(track, out var parent))
                    track = parent;
                return track;
            }
            foreach (var group in conceptGroups)
            {
                var members = group.TrackIds.Where(mapped.Contains).Select(Find).Distinct(StringComparer.Ordinal).ToArray();
                foreach (var member in members.Skip(1))
                    representatives[member] = members[0];
            }

            var edges = enabled.Where(rule => rule.AllowedConceptIds.Contains(conceptGroups.Key) &&
                mapped.Contains(rule.SourceTrackId) && mapped.Contains(rule.TargetTrackId))
                .Select(rule => (Find(rule.SourceTrackId), Find(rule.TargetTrackId)));
            if (HasCycle(edges))
                throw new MasteryRuleException($"通用同步与单向继承在概念 {conceptGroups.Key} 上形成环路。");
        }

        void CheckTrack(string id)
        {
            if (!eligibleTracks.Contains(id))
                throw new MasteryRuleException($"规则引用不存在或不参与语言继承的清单（{id}）。");
        }
        void CheckConcept(string id)
        {
            if (!concepts.Contains(id))
                throw new MasteryRuleException($"规则引用不存在的概念（{id}）。");
        }
    }

    public Dictionary<string, ResolvedMastery> Resolve()
    {
        Validate();
        var states = records.GroupBy(record => record.TopicId).ToDictionary(group => group.Key,
            group => group.Any(record => record.State == MasteryState.OverrideUnmastered)
                ? MasteryState.OverrideUnmastered : group.Last().State, StringComparer.Ordinal);
        var topicsByTrackConcept = catalog.Topics.Where(topic => eligibleTracks.Contains(topic.TrackId) && topic.ConceptId is not null)
            .ToLookup(topic => (topic.TrackId, topic.ConceptId));
        var outgoing = rules.Where(rule => rule.IsEnabled).ToLookup(rule => rule.SourceTrackId);
        var enabledGroups = syncEnabled ? syncGroups.ToLookup(group => group.ConceptId) : null;
        var paths = new Dictionary<string, List<ResolvedMastery.Source>>(StringComparer.Ordinal);

        foreach (var topic in catalog.Topics.Where(topic => states.TryGetValue(topic.Id, out var state) && state == MasteryState.DirectMastered))
        {
            Propagate(topic, new ResolvedMastery.Source(MasterySourceKind.Direct, [topic.Id]));
            if (enabledGroups is null || topic.ConceptId is null || !eligibleTracks.Contains(topic.TrackId))
                continue;
            var targets = enabledGroups[topic.ConceptId].Where(group => group.TrackIds.Contains(topic.TrackId))
                .SelectMany(group => group.TrackIds).Where(track => track != topic.TrackId).Distinct(StringComparer.Ordinal);
            foreach (var track in targets)
                foreach (var match in Matching(track, topic.ConceptId))
                    Propagate(match, new ResolvedMastery.Source(MasterySourceKind.Synchronized, [topic.Id, match.Id]));
        }

        return catalog.Topics.ToDictionary(topic => topic.Id, topic =>
        {
            var sources = paths.TryGetValue(topic.Id, out var found) ? found.ToArray() : [];
            var state = states.TryGetValue(topic.Id, out var explicitState) ? explicitState switch
            {
                MasteryState.Understood => ResolvedMasteryState.Understood,
                MasteryState.Familiar => ResolvedMasteryState.Familiar,
                MasteryState.DirectMastered => ResolvedMasteryState.DirectMastered,
                _ => ResolvedMasteryState.OverrideUnmastered
            } : sources.Any(source => source.Kind == MasterySourceKind.Synchronized) ? ResolvedMasteryState.Synchronized
                : sources.Length > 0 ? ResolvedMasteryState.Inherited : ResolvedMasteryState.Unknown;
            return new ResolvedMastery(state, sources, topic.ConceptId is not null && AgnosticConcept.IdenticalSyntaxIds.Contains(topic.ConceptId));
        }, StringComparer.Ordinal);

        IEnumerable<Topic> Matching(string trackId, string conceptId) =>
            topicsByTrackConcept[(trackId, conceptId)].Where(topic =>
                !states.TryGetValue(topic.Id, out var state) || state == MasteryState.DirectMastered);

        void Propagate(Topic start, ResolvedMastery.Source provenance)
        {
            var pending = new Stack<(Topic Topic, ResolvedMastery.Source Source)>();
            pending.Push((start, provenance));
            while (pending.TryPop(out var current))
            {
                var (topic, source) = current;
                if (!paths.TryGetValue(topic.Id, out var entries))
                    paths[topic.Id] = entries = [];
                entries.Add(source);
                if (topic.ConceptId is null || !eligibleTracks.Contains(topic.TrackId))
                    continue;
                var targets = outgoing[topic.TrackId].Where(rule => rule.AllowedConceptIds.Contains(topic.ConceptId))
                    .Select(rule => rule.TargetTrackId).Distinct(StringComparer.Ordinal);
                foreach (var target in targets)
                    foreach (var match in Matching(target, topic.ConceptId))
                        pending.Push((match, new ResolvedMastery.Source(MasterySourceKind.Inherited, [.. source.TopicIds, match.Id])));
            }
        }
    }

    public bool HasAutomaticMastery(string topicId) =>
        new MasteryResolver(catalog, records.Where(record => record.TopicId != topicId), rules, syncGroups, syncEnabled)
            .Resolve().TryGetValue(topicId, out var result) &&
        result.State is ResolvedMasteryState.Synchronized or ResolvedMasteryState.Inherited;

    private static bool HasCycle(IEnumerable<(string Source, string Target)> edges)
    {
        var outgoing = edges.ToLookup(edge => edge.Source, edge => edge.Target);
        var incoming = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var edgesFromSource in outgoing)
        {
            incoming.TryAdd(edgesFromSource.Key, 0);
            foreach (var target in edgesFromSource)
                incoming[target] = incoming.GetValueOrDefault(target) + 1;
        }
        var roots = new Queue<string>(incoming.Where(pair => pair.Value == 0).Select(pair => pair.Key));
        var remaining = incoming.Count;
        while (roots.TryDequeue(out var root))
        {
            remaining--;
            foreach (var target in outgoing[root])
                if (--incoming[target] == 0)
                    roots.Enqueue(target);
        }
        return remaining != 0;
    }
}
