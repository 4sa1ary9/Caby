using CabyCore.Models;

namespace CabyCore.Domain;

public sealed class TeachingNavigation
{
    private readonly HashSet<string> _collapsedTopics = new(StringComparer.Ordinal);

    public string? CardTopicId { get; private set; }
    public IReadOnlyList<string> SelectedTopicIds { get; private set; } = [];
    public IReadOnlyList<SourceSpan> SelectedSpans { get; private set; } = [];

    public int? CardIndex(IReadOnlyList<Lesson> lessons)
    {
        if (lessons.Count == 0)
            return null;
        for (int index = 0; index < lessons.Count; index++)
            if (lessons[index].TopicId == CardTopicId)
                return index;
        return 0;
    }

    public bool MoveCard(int offset, IReadOnlyList<Lesson> lessons)
    {
        if (CardIndex(lessons) is not int index)
            return false;
        long destination = (long)index + offset;
        if (destination >= 0 && destination < lessons.Count)
            ShowCard(lessons[(int)destination].TopicId);
        return true;
    }

    public void ShowCard(string topicId) => CardTopicId = topicId;

    public bool IsCollapsed(string topicId) => _collapsedTopics.Contains(topicId);

    public void SetCollapsed(string topicId, bool isCollapsed)
    {
        if (isCollapsed)
            _collapsedTopics.Add(topicId);
        else
            _collapsedTopics.Remove(topicId);
    }

    public void Locate(string topicId, IReadOnlyList<Lesson> lessons)
    {
        var lesson = lessons.FirstOrDefault(lesson => lesson.TopicId == topicId);
        if (lesson is null)
            return;
        SelectedTopicIds = [topicId];
        SelectedSpans = lesson.Spans;
        _collapsedTopics.Remove(topicId);
        ShowCard(topicId);
    }

    public string? SelectSource(int offset, AnnotationOutput? annotation, IReadOnlyList<Lesson> lessons)
    {
        int? sourceOffset = annotation is null ? offset : annotation.SourceOffset(offset);
        if (sourceOffset is not int originalOffset)
            return null;

        var matches = lessons
            .Where(lesson => lesson.Spans.Any(span =>
                originalOffset >= span.Location && (long)originalOffset - span.Location < span.Length))
            .Select(lesson => lesson.TopicId)
            .Distinct(StringComparer.Ordinal)
            .ToArray();
        if (matches.Length == 1)
        {
            Locate(matches[0], lessons);
            return matches[0];
        }

        SelectedTopicIds = matches;
        SelectedSpans = [];
        return null;
    }

    public IReadOnlyList<TextRange> HighlightedRanges(AnnotationOutput? annotation) =>
        SelectedSpans.SelectMany(span =>
            annotation?.AnnotatedRanges(span.Location, span.Length) ?? [new TextRange(span.Location, span.Length)])
            .ToArray();
}
