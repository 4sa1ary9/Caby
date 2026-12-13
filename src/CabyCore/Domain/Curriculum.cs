using System.Collections.Frozen;
using System.Text;
using System.Text.Json.Serialization;
using CabyCore.Models;

namespace CabyCore.Domain;

[JsonConverter(typeof(CamelCaseEnumConverter<CurriculumOrigin>))]
public enum CurriculumOrigin { BuiltIn, Custom, Discovered }
[JsonConverter(typeof(CamelCaseEnumConverter<TrackKind>))]
public enum TrackKind { Language, Tool, General, Framework }

public sealed record AgnosticConcept(string Id, string Name)
{
    public static FrozenSet<string> IdenticalSyntaxIds { get; } = new[]
    {
        "concept.js_optional_nullish", "concept.js_optional_chain", "concept.js_nullish",
        "concept.js_scope", "concept.js_destructuring", "concept.js_template_string",
        "concept.js_array_methods", "concept.js_equality", "concept.js_prototype"
    }.ToFrozenSet(StringComparer.Ordinal);
}

public sealed record Track(string Id, string Name)
{
    public TrackKind Kind { get; set; } = TrackKind.Language;
    public string[] Aliases { get; set; } = [];
    public CurriculumOrigin Origin { get; set; } = CurriculumOrigin.Custom;
}

public sealed record Topic(string Id, [property: JsonPropertyName("trackID")] string TrackId, string Name)
{
    public string[] Aliases { get; set; } = [];
    [JsonPropertyName("conceptID")] public string? ConceptId { get; set; }
    [JsonPropertyName("parentID")] public string? ParentId { get; set; }
    public int Version { get; set; } = 1;
    public CurriculumOrigin Origin { get; set; } = CurriculumOrigin.Custom;
    public string? Dialect { get; set; }
    public string? FrameworkVersion { get; set; }
    public bool IsBasic { get; set; }
}

public sealed record InheritanceRule(
    [property: JsonPropertyName("sourceTrackID")] string SourceTrackId,
    [property: JsonPropertyName("targetTrackID")] string TargetTrackId)
{
    public bool IsEnabled { get; set; } = true;
    [JsonPropertyName("allowedConceptIDs")] public string[] AllowedConceptIds { get; set; } = [];
}

public sealed record Curriculum
{
    public int Version { get; set; } = 1;
    [JsonRequired] public Track[] Tracks { get; set; } = [];
    [JsonRequired] public Topic[] Topics { get; set; } = [];
    public AgnosticConcept[] Concepts { get; set; } = [];
    public InheritanceRule[] InheritanceRules { get; set; } = [];
    [JsonPropertyName("defaultSyncConceptIDs")] public string[] DefaultSyncConceptIds { get; set; } = [];

    /// <summary>内置清单当前版本，与 curriculum.json 的 version 保持一致；已有数据库低于它时启动时升级。</summary>
    public const int BundledVersion = 3;

    public static Curriculum LoadBundled() =>
        CabyJsonContext.LoadBundled("curriculum", CabyJsonContext.Default.Curriculum);

    /// <summary>
    /// 换成新版内置清单：内置清单、知识点和概念按稳定 ID 取新版（内置项不可在应用内编辑），新增内置项按新版顺序加入；
    /// 用户自建项与新版不再包含的旧内置项原样留在后面。继承规则的开关与用户调整过的白名单保持不变，
    /// 只把新版首次出现的概念加入对应内置边的白名单。
    /// </summary>
    public Curriculum UpgradedTo(Curriculum bundled)
    {
        var newConceptIds = bundled.Concepts.Select(concept => concept.Id)
            .Except(Concepts.Select(concept => concept.Id), StringComparer.Ordinal).ToHashSet(StringComparer.Ordinal);
        return this with
        {
            Version = bundled.Version,
            Tracks = Merge(bundled.Tracks, Tracks, track => track.Id),
            Topics = Merge(bundled.Topics, Topics, topic => topic.Id),
            Concepts = Merge(bundled.Concepts, Concepts, concept => concept.Id),
            DefaultSyncConceptIds = DefaultSyncConceptIds.Union(bundled.DefaultSyncConceptIds, StringComparer.Ordinal).ToArray(),
            InheritanceRules = InheritanceRules.Select(rule =>
            {
                var latest = bundled.InheritanceRules.FirstOrDefault(item =>
                    item.SourceTrackId == rule.SourceTrackId && item.TargetTrackId == rule.TargetTrackId);
                if (latest is null)
                    return rule;
                var added = latest.AllowedConceptIds
                    .Where(id => newConceptIds.Contains(id) && !rule.AllowedConceptIds.Contains(id, StringComparer.Ordinal))
                    .ToArray();
                return added.Length == 0 ? rule : rule with { AllowedConceptIds = [.. rule.AllowedConceptIds, .. added] };
            }).ToArray()
        };

        static T[] Merge<T>(T[] latest, T[] current, Func<T, string> id)
        {
            var ids = latest.Select(id).ToHashSet(StringComparer.Ordinal);
            return [.. latest, .. current.Where(item => !ids.Contains(id(item)))];
        }
    }

    public Track? FindTrack(string nameOrAlias, TrackKind? kind = null) => Find(
        Tracks.Where(track => kind is null || track.Kind == kind), nameOrAlias,
        track => track.Id, track => track.Name, track => track.Aliases);

    public Topic? FindTopic(string nameOrAlias, string trackId) => Find(
        Topics.Where(topic => topic.TrackId == trackId), nameOrAlias,
        topic => topic.Id, topic => topic.Name, topic => topic.Aliases);

    public Topic[] TopicsForBatch(string trackId, bool basicOnly = false, string? dialect = null) =>
        Topics.Where(topic => topic.TrackId == trackId && (!basicOnly || topic.IsBasic) &&
            (dialect is null || topic.Dialect is null || topic.Dialect == dialect)).ToArray();

    public Topic[] DescendantsForBatch(string topicId, string? dialect = null)
    {
        var children = Topics.Where(topic => topic.ParentId is not null).ToLookup(topic => topic.ParentId);
        var pending = new Queue<string>();
        var ids = new HashSet<string>(StringComparer.Ordinal) { topicId };
        pending.Enqueue(topicId);
        while (pending.TryDequeue(out var parent))
            foreach (var child in children[parent])
                if (ids.Add(child.Id))
                    pending.Enqueue(child.Id);
        return Topics.Where(topic => ids.Contains(topic.Id) &&
            (dialect is null || topic.Dialect is null || topic.Dialect == dialect)).ToArray();
    }

    public Curriculum AddCustomTrack(Track track, bool copyGeneralTopics = false)
    {
        if (string.IsNullOrWhiteSpace(track.Id) || string.IsNullOrWhiteSpace(track.Name) ||
            Tracks.Any(item => SameName(item.Id, track.Id) || SameName(item.Name, track.Name)))
            throw new ArgumentException("清单 ID 或名称无效或已存在。", nameof(track));

        var template = copyGeneralTopics ? TopicsForBatch("general") : [];
        var clonedIds = template.ToDictionary(topic => topic.Id, topic => track.Id + "." + topic.Id.Split('.', 2)[^1]);
        var cloned = template.Select(topic => topic with
        {
            Id = clonedIds[topic.Id], TrackId = track.Id, Origin = CurriculumOrigin.Custom,
            ParentId = topic.ParentId is null ? null : clonedIds[topic.ParentId]
        });
        if (Topics.Any(topic => clonedIds.ContainsValue(topic.Id)))
            throw new ArgumentException("从通用清单复制的知识点 ID 已存在。", nameof(track));

        return this with
        {
            Tracks = [.. Tracks, track with { Origin = CurriculumOrigin.Custom }],
            Topics = [.. Topics, .. cloned]
        };
    }

    public (Curriculum Catalog, Topic Topic) CollectDiscoveredTopic(DiscoveredTopic candidate)
    {
        var track = FindTrack(candidate.Track) ?? throw new ArgumentException("找不到候选知识点对应的清单。", nameof(candidate));
        if (string.IsNullOrWhiteSpace(candidate.Name))
            throw new ArgumentException("候选知识点缺少名称。", nameof(candidate));

        var candidates = new[] { candidate.Name }.Concat(candidate.Aliases).Where(name => !string.IsNullOrWhiteSpace(name))
            .DistinctBy(Key, StringComparer.OrdinalIgnoreCase).ToArray();
        var existing = Topics.Where(topic => topic.TrackId == track.Id &&
            candidates.Any(name => SameName(name, topic.Name) || topic.Aliases.Any(alias => SameName(name, alias)))).ToArray();
        var exact = existing.FirstOrDefault(topic => SameName(topic.Name, candidate.Name));
        if (exact is not null || existing.Length == 1)
            return (this, exact ?? existing[0]);
        if (existing.Length > 1)
            throw new ArgumentException("候选知识点的别名对应多个已有知识点。", nameof(candidate));

        var topic = new Topic(track.Id + "." + Guid.NewGuid().ToString("N"), track.Id, candidate.Name.Trim())
        {
            Aliases = candidates.Skip(1).Select(name => name.Trim()).ToArray(),
            Origin = CurriculumOrigin.Discovered
        };
        return (this with { Topics = [.. Topics, topic] }, topic);
    }

    private static T? Find<T>(IEnumerable<T> items, string value, Func<T, string> id, Func<T, string> name,
        Func<T, string[]> aliases) where T : class
    {
        if (string.IsNullOrWhiteSpace(value))
            return null;

        var source = items.ToArray();
        var byId = source.FirstOrDefault(item => SameName(value, id(item)));
        var byName = source.Where(item => SameName(value, name(item))).Take(2).ToArray();
        if (byId is not null || byName.Length == 1)
            return byId ?? byName[0];

        var matches = source.Where(item => aliases(item).Any(alias => SameName(value, alias))).Take(2).ToArray();
        return byName.Length == 0 && matches.Length == 1 ? matches[0] : null;
    }

    private static string Key(string value) => value.Trim().Normalize(NormalizationForm.FormKC);
    private static bool SameName(string a, string b) => StringComparer.OrdinalIgnoreCase.Equals(Key(a), Key(b));
}
