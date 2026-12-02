using System.Text.Json.Serialization;
using CabyCore.Domain;

namespace CabyCore.Models;

[JsonConverter(typeof(CamelCaseEnumConverter<CaptureSourceKind>))]
public enum CaptureSourceKind { Uia, Clipboard, Manual, Ocr }

public readonly record struct PointD(double X, double Y);
public readonly record struct RectD(double X, double Y, double Width, double Height)
{
    [JsonIgnore] public double Right => X + Width;
    [JsonIgnore] public double Bottom => Y + Height;
}

public sealed record SourceSnapshot(string Text, CaptureSourceKind Kind)
{
    public int? ProcessId { get; set; }
    public string? ProcessName { get; set; }
    public string? WindowTitle { get; set; }
    public string? DocumentPath { get; set; }
    public RectD? SelectionBounds { get; set; }
    public SourceSpan? SelectedRange { get; set; }
}

[JsonConverter(typeof(CamelCaseEnumConverter<TeachingSection>))]
public enum TeachingSection
{
    [JsonStringEnumMemberName("OVERVIEW")] Overview,
    [JsonStringEnumMemberName("SYNTAX")] Syntax,
    [JsonStringEnumMemberName("TOPICS")] Topics,
    [JsonStringEnumMemberName("FOLLOWUP")] FollowUp,
    [JsonStringEnumMemberName("WARNINGS")] Warnings
}

[JsonConverter(typeof(CamelCaseEnumConverter<TeachingMode>))]
public enum TeachingMode { LogicOnly, LogicAndSyntax, SyntaxOnly }

[JsonConverter(typeof(CamelCaseEnumConverter<TeachingPartition>))]
public enum TeachingPartition { Overview, Syntax, FollowUp }

public static class TeachingSections
{
    public static TeachingSection[] Sections(this TeachingMode mode) => mode switch
    {
        TeachingMode.LogicOnly => [TeachingSection.Overview],
        TeachingMode.LogicAndSyntax => [TeachingSection.Overview, TeachingSection.Syntax, TeachingSection.Topics],
        TeachingMode.SyntaxOnly => [TeachingSection.Syntax, TeachingSection.Topics],
        _ => throw new ArgumentOutOfRangeException(nameof(mode))
    };

    public static TeachingSection[] Sections(this TeachingPartition partition) => partition switch
    {
        TeachingPartition.Overview => [TeachingSection.Overview],
        TeachingPartition.Syntax => [TeachingSection.Syntax, TeachingSection.Topics],
        TeachingPartition.FollowUp => [TeachingSection.FollowUp],
        _ => throw new ArgumentOutOfRangeException(nameof(partition))
    };
}

public sealed record PromptContext(string Text, string? FileOrWindowName = null);

public sealed record TeachingFollowUp(string Question)
{
    public sealed record Turn(string Question, string Answer);

    [JsonPropertyName("topicID")] public string? TopicId { get; set; }
    public string? RelatedExplanation { get; set; }
    public Turn[] RecentTurns { get; set; } = [];
}

public sealed record Lesson
{
    [JsonPropertyName("topic_id")] public string TopicId { get; set; } = "";
    public TeachingDepth Depth { get; set; }
    [JsonPropertyName("source_refs")] public SourceReference[] SourceRefs { get; set; } = [];
    public SourceSpan[] Spans { get; set; } = [];
    public string? Title { get; set; }
    public string Body { get; set; } = "";
}

public sealed record DiscoveredTopic
{
    [JsonPropertyName("candidate_id")] public string CandidateId { get; set; } = "";
    public string Track { get; set; } = "";
    public string Name { get; set; } = "";
    public string[] Aliases { get; set; } = [];
    [JsonPropertyName("source_refs")] public SourceReference[] SourceRefs { get; set; } = [];
}

public sealed record TopicMatches
{
    [JsonPropertyName("matched_ids")] public string[] MatchedIds { get; set; } = [];
    public DiscoveredTopic[] Discovered { get; set; } = [];
    [JsonPropertyName("source_refs")] public Dictionary<string, SourceReference[]>? MatchedReferences { get; set; }
}

[JsonConverter(typeof(CamelCaseEnumConverter<TeachingStatus>))]
public enum TeachingStatus { Structured, Partial, Unstructured, Invalid }

public sealed record TeachingResult
{
    public string Overview { get; set; } = "";
    public Lesson[] Lessons { get; set; } = [];
    public TopicMatches? Topics { get; set; }
    public string Warnings { get; set; } = "";
    public string FollowUp { get; set; } = "";
    public string? MarkdownFallback { get; set; }
    public TeachingStatus Status { get; set; } = TeachingStatus.Partial;
    public TeachingSection[] CompletedSections { get; set; } = [];

    public TeachingResult? Partition(TeachingPartition partition)
    {
        var sections = partition.Sections();
        if (Status != TeachingStatus.Structured || !sections.All(CompletedSections.Contains))
            return null;

        var projected = new TeachingResult
        {
            Status = TeachingStatus.Structured,
            CompletedSections = CompletedSections.Where(s => sections.Contains(s) || s == TeachingSection.Warnings).ToArray(),
            Warnings = CompletedSections.Contains(TeachingSection.Warnings) ? Warnings : ""
        };
        return partition switch
        {
            TeachingPartition.Overview when !string.IsNullOrWhiteSpace(Overview) => projected with { Overview = Overview },
            TeachingPartition.Syntax when Topics is not null => projected with { Lessons = Lessons, Topics = Topics },
            TeachingPartition.FollowUp when !string.IsNullOrWhiteSpace(FollowUp) => projected with { FollowUp = FollowUp },
            _ => null
        };
    }

    public TeachingResult Apply(TeachingStreamEvent streamEvent) => streamEvent switch
    {
        TeachingStreamEvent.TextDelta(TeachingSection.Overview, _, var text) => this with { Overview = Overview + text },
        TeachingStreamEvent.TextDelta(TeachingSection.Warnings, _, var text) => this with { Warnings = Warnings + text },
        TeachingStreamEvent.TextDelta(TeachingSection.FollowUp, _, var text) => this with { FollowUp = FollowUp + text },
        TeachingStreamEvent.TextDelta(TeachingSection.Syntax, var id, var text) =>
            this with { Lessons = Lessons.Select(lesson => lesson.TopicId == id ? lesson with { Body = lesson.Body + text } : lesson).ToArray() },
        TeachingStreamEvent.LessonStarted(var lesson) when !Lessons.Any(item => item.TopicId == lesson.TopicId) =>
            this with { Lessons = [.. Lessons, lesson] },
        TeachingStreamEvent.LessonLocated(var id, var spans) =>
            this with { Lessons = Lessons.Select(lesson => lesson.TopicId == id ? lesson with { Spans = spans } : lesson).ToArray() },
        TeachingStreamEvent.TopicsReceived(var topics) => this with { Topics = topics },
        TeachingStreamEvent.SectionCompleted(var section) when !CompletedSections.Contains(section) =>
            this with { CompletedSections = [.. CompletedSections, section] },
        _ => this
    };

    public TeachingResult Merge(TeachingResult incoming)
    {
        bool Replaces(TeachingSection section) =>
            incoming.CompletedSections.Contains(section) &&
            (incoming.Status == TeachingStatus.Structured || !CompletedSections.Contains(section));
        var replacesSyntax = Replaces(TeachingSection.Syntax);
        var lessons = replacesSyntax || Lessons.Length == 0 ? incoming.Lessons : Lessons;
        var completed = CompletedSections.Union(incoming.CompletedSections).Order().ToArray();
        var hasIncomplete = AddsUnvalidatedSection(this, incoming) || AddsUnvalidatedSection(incoming, this);
        var status = hasIncomplete ? TeachingStatus.Partial
            : incoming.Status == TeachingStatus.Unstructured && incoming.MarkdownFallback is not null ? TeachingStatus.Unstructured
            : Status == TeachingStatus.Structured || incoming.Status == TeachingStatus.Structured ? TeachingStatus.Structured
            : Status == TeachingStatus.Unstructured || incoming.Status == TeachingStatus.Unstructured ? TeachingStatus.Unstructured
            : Status == TeachingStatus.Partial || incoming.Status == TeachingStatus.Partial ? TeachingStatus.Partial
            : TeachingStatus.Invalid;

        return this with
        {
            Overview = Replaces(TeachingSection.Overview) || Overview.Length == 0 ? incoming.Overview : Overview,
            Lessons = lessons,
            Topics = Replaces(TeachingSection.Topics) ? incoming.Topics : Topics ?? incoming.Topics,
            FollowUp = Replaces(TeachingSection.FollowUp) || FollowUp.Length == 0 ? incoming.FollowUp : FollowUp,
            Warnings = Replaces(TeachingSection.Warnings) || Warnings.Length == 0 ? incoming.Warnings : Warnings,
            MarkdownFallback = status == TeachingStatus.Structured ? null : incoming.MarkdownFallback ?? MarkdownFallback,
            CompletedSections = completed,
            Status = status
        };
    }

    private static bool AddsUnvalidatedSection(TeachingResult candidate, TeachingResult other)
    {
        if (candidate.Status != TeachingStatus.Partial)
            return false;
        bool Unvalidated(TeachingSection section) => other.Status != TeachingStatus.Structured ||
            !other.CompletedSections.Contains(section);
        return (candidate.Overview.Length > 0 && Unvalidated(TeachingSection.Overview)) ||
            ((candidate.Lessons.Length > 0 || candidate.CompletedSections.Contains(TeachingSection.Syntax)) &&
             Unvalidated(TeachingSection.Syntax)) ||
            (candidate.Topics is not null && Unvalidated(TeachingSection.Topics)) ||
            (candidate.FollowUp.Length > 0 && Unvalidated(TeachingSection.FollowUp));
    }
}

public abstract record TeachingStreamEvent
{
    public sealed record TextDelta(TeachingSection Section, string? TopicId, string Text) : TeachingStreamEvent;
    public sealed record LessonStarted(Lesson Lesson) : TeachingStreamEvent;
    public sealed record LessonLocated(string TopicId, SourceSpan[] Spans) : TeachingStreamEvent;
    public sealed record TopicsReceived(TopicMatches Topics) : TeachingStreamEvent;
    public sealed record SectionCompleted(TeachingSection Section) : TeachingStreamEvent;
}
