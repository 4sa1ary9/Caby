using System.Text.Json;
using System.Text.Json.Serialization.Metadata;
using CabyCore.Domain;
using CabyCore.Models;

namespace CabyCore.Persistence;

public enum KnowledgeImportStrategy { PreferLocal, PreferImported, Replace }
public sealed record KnowledgeImportPreview(int NewTracks, int NewTopics, string[] Conflicts);
public sealed record KnowledgeDocument(int Version, KnowledgeData Knowledge);

public static class KnowledgeTransfer
{
    public const int Version = 1;

    public static byte[] Export(KnowledgeData knowledge) =>
        JsonSerializer.SerializeToUtf8Bytes(new KnowledgeDocument(Version, knowledge), CabyJsonContext.Default.KnowledgeDocument);

    public static KnowledgeData Read(ReadOnlySpan<byte> document)
    {
        KnowledgeDocument? decoded;
        try
        {
            decoded = JsonSerializer.Deserialize(document, CabyJsonContext.Default.KnowledgeDocument);
        }
        catch (JsonException error)
        {
            throw new DataStoreException("知识库导入文件格式无效。", error);
        }

        if (decoded is null || decoded.Knowledge is null)
            throw new DataStoreException("导入文件缺少知识库内容。");
        if (decoded.Version != Version)
            throw new DataStoreException($"此版本的 Caby 无法导入版本 {decoded.Version} 的知识库。");
        Validate(decoded.Knowledge);
        return decoded.Knowledge;
    }

    public static KnowledgeImportPreview Preview(KnowledgeData incoming, KnowledgeData local)
    {
        Validate(incoming);
        var before = local.Catalog;
        var after = incoming.Catalog;
        var json = CabyJsonContext.Default;
        var conflicts = new List<string>();

        int newTracks = Compare(before.Tracks, after.Tracks, item => item.Id, json.Track);
        int newTopics = Compare(before.Topics, after.Topics, item => item.Id, json.Topic);
        Compare(before.Concepts, after.Concepts, item => item.Id, json.AgnosticConcept);
        Compare(before.InheritanceRules, after.InheritanceRules, EdgeId, json.InheritanceRule);
        Compare(local.Mastery, incoming.Mastery, item => item.TopicId, json.MasteryRecord);
        Compare(local.SyncGroups, incoming.SyncGroups, GroupId, json.ConceptSyncGroup);
        Compare(local.Reviews, incoming.Reviews, item => item.Id, json.ReviewRecord);
        if (!Equal(local.Learner, incoming.Learner, json.LearnerProfile))
            conflicts.Add("学习画像");
        if (local.TeachingLanguage != incoming.TeachingLanguage || local.KeepsEnglishTerms != incoming.KeepsEnglishTerms
            || local.InheritancePolicy != incoming.InheritancePolicy || local.SyncEnabled != incoming.SyncEnabled)
            conflicts.Add("教学偏好");

        return new KnowledgeImportPreview(newTracks, newTopics, conflicts.Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal).ToArray());

        int Compare<T, TId>(T[] existing, T[] imported, Func<T, TId> id, JsonTypeInfo<T> type) where TId : notnull
        {
            var byId = existing.ToDictionary(id);
            int additions = 0;
            foreach (var item in imported)
            {
                var key = id(item);
                if (!byId.TryGetValue(key, out var original))
                    additions++;
                else if (!Equal(original, item, type))
                    conflicts.Add(key.ToString()!.Replace('\0', ','));
            }
            return additions;
        }
    }

    public static KnowledgeData Apply(KnowledgeData incoming, KnowledgeData local, KnowledgeImportStrategy strategy = KnowledgeImportStrategy.PreferLocal)
    {
        Validate(incoming);
        if (strategy == KnowledgeImportStrategy.Replace)
            return incoming;

        var (preferred, other) = strategy switch
        {
            KnowledgeImportStrategy.PreferLocal => (local, incoming),
            KnowledgeImportStrategy.PreferImported => (incoming, local),
            _ => throw new ArgumentOutOfRangeException(nameof(strategy))
        };
        var first = preferred.Catalog;
        var second = other.Catalog;
        var merged = preferred with
        {
            Catalog = first with
            {
                Version = Math.Max(first.Version, second.Version),
                Tracks = Merge(first.Tracks, second.Tracks, item => item.Id),
                Topics = Merge(first.Topics, second.Topics, item => item.Id),
                Concepts = Merge(first.Concepts, second.Concepts, item => item.Id),
                InheritanceRules = Merge(first.InheritanceRules, second.InheritanceRules, EdgeId),
                DefaultSyncConceptIds = first.DefaultSyncConceptIds.Union(second.DefaultSyncConceptIds, StringComparer.Ordinal).ToArray()
            },
            Mastery = Merge(preferred.Mastery, other.Mastery, item => item.TopicId),
            SyncGroups = Merge(preferred.SyncGroups, other.SyncGroups, GroupId),
            Reviews = Merge(preferred.Reviews, other.Reviews, item => item.Id)
        };
        Validate(merged);
        return merged;
    }

    public static void Validate(KnowledgeData knowledge)
    {
        var catalog = knowledge.Catalog;
        var learner = knowledge.Learner;
        if (catalog is null || learner is null || catalog.Version <= 0 || !ValidText(knowledge.TeachingLanguage)
            || !Enum.IsDefined(knowledge.InheritancePolicy))
            throw new DataStoreException("知识库的版本、画像或教学偏好无效。");

        var tracks = Index(catalog.Tracks, item => RequiredId(item.Id));
        var topics = Index(catalog.Topics, item => RequiredId(item.Id));
        var concepts = Index(catalog.Concepts, item => RequiredId(item.Id));
        var rules = Index(catalog.InheritanceRules, item => (RequiredId(item.SourceTrackId), RequiredId(item.TargetTrackId)));
        var groups = Index(knowledge.SyncGroups, GroupId);
        var mastery = Index(knowledge.Mastery, item => RequiredId(item.TopicId));
        var reviews = Index(knowledge.Reviews, item => item.Id);

        if (tracks.Values.Any(track => !ValidText(track.Name) || !ValidTexts(track.Aliases)
                || !Enum.IsDefined(track.Kind) || !Enum.IsDefined(track.Origin))
            || concepts.Values.Any(concept => !ValidText(concept.Name))
            || topics.Values.Any(topic => !ValidText(topic.Name) || !ValidTexts(topic.Aliases)
                || topic.Version <= 0 || !Enum.IsDefined(topic.Origin)))
            throw new DataStoreException("清单、概念或知识点的内容无效。");

        if (!ValidTexts(learner.Tags)
            || Ids(learner.PrimaryTrackIds).Any(id => !tracks.TryGetValue(id, out var track) || track.Kind == TrackKind.Framework)
            || Ids(learner.EnabledFrameworkIds).Any(id => !tracks.TryGetValue(id, out var track) || track.Kind != TrackKind.Framework))
            throw new DataStoreException("学习画像引用了无效的清单。");

        if (topics.Values.Any(topic => !tracks.ContainsKey(RequiredId(topic.TrackId))
                || (topic.ConceptId is not null && !concepts.ContainsKey(RequiredId(topic.ConceptId))))
            || Ids(catalog.DefaultSyncConceptIds).Any(id => !concepts.ContainsKey(id))
            || mastery.Values.Any(record => !topics.ContainsKey(record.TopicId) || !Enum.IsDefined(record.State))
            || reviews.Values.Any(review => review.Id == Guid.Empty || !topics.ContainsKey(RequiredId(review.TopicId))))
            throw new DataStoreException("知识记录引用了不存在的 ID 或包含无效状态。");

        foreach (var rule in rules.Values)
            _ = Ids(rule.AllowedConceptIds);

        var validated = new HashSet<string>(StringComparer.Ordinal);
        foreach (var root in topics.Values)
        {
            var path = new HashSet<string>(StringComparer.Ordinal);
            var topic = root;
            while (!validated.Contains(topic.Id))
            {
                if (!path.Add(topic.Id))
                    throw new DataStoreException($"知识点 {root.Id} 的父项关系形成环路。");
                if (topic.ParentId is null)
                    break;
                if (!topics.TryGetValue(RequiredId(topic.ParentId), out var parent) || parent.TrackId != root.TrackId)
                    throw new DataStoreException($"知识点 {topic.Id} 的父项不存在或属于其他清单。");
                topic = parent;
            }
            validated.UnionWith(path);
        }

        knowledge.CreateResolver().Validate();
    }

    private static (string Source, string Target) EdgeId(InheritanceRule rule) =>
        (rule.SourceTrackId, rule.TargetTrackId);

    private static (string Concept, string Tracks) GroupId(ConceptSyncGroup group)
    {
        var tracks = Ids(group.TrackIds);
        if (tracks.Count < 2)
            throw new DataStoreException("同步组至少需要两个清单。");
        return (RequiredId(group.ConceptId), string.Join('\0', tracks.Order(StringComparer.Ordinal)));
    }

    private static string RequiredId(string? value) => ValidText(value)
        ? value!
        : throw new DataStoreException("存在空或无效的 ID。");

    private static bool ValidText(string? value) => !string.IsNullOrWhiteSpace(value) && !value.Contains('\0');

    private static bool ValidTexts(string[]? values) => values is not null && values.All(ValidText);

    private static HashSet<string> Ids(string[]? values)
    {
        if (values is null)
            throw new DataStoreException("缺少 ID 列表。");

        var ids = new HashSet<string>(StringComparer.Ordinal);
        foreach (string id in values)
            if (!ids.Add(RequiredId(id)))
                throw new DataStoreException("存在重复 ID。");
        return ids;
    }

    private static Dictionary<TId, T> Index<T, TId>(T[]? items, Func<T, TId> id) where T : class where TId : notnull
    {
        if (items is null)
            throw new DataStoreException("知识库缺少必需列表。");

        var index = new Dictionary<TId, T>();
        foreach (var item in items)
            if (item is null || !index.TryAdd(id(item), item))
                throw new DataStoreException("知识库存在空记录或重复 ID。");
        return index;
    }

    private static T[] Merge<T, TId>(T[] preferred, T[] other, Func<T, TId> id)
    {
        var ids = preferred.Select(id).ToHashSet();
        return [.. preferred, .. other.Where(item => !ids.Contains(id(item)))];
    }

    private static bool Equal<T>(T a, T b, JsonTypeInfo<T> type) =>
        JsonSerializer.SerializeToUtf8Bytes(a, type).AsSpan().SequenceEqual(JsonSerializer.SerializeToUtf8Bytes(b, type));
}
