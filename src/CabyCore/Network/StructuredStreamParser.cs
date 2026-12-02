using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using CabyCore.Domain;
using CabyCore.Models;

namespace CabyCore.Network;

internal sealed record ProtocolLessonHeader(
    [property: JsonRequired, JsonPropertyName("topic_id")] string? TopicId,
    [property: JsonRequired] TeachingDepth Depth,
    [property: JsonRequired, JsonPropertyName("source_refs")] SourceReference[]? SourceRefs,
    string? Title);

internal sealed record ProtocolTopics(
    [property: JsonRequired, JsonPropertyName("matched_ids")] string[]? MatchedIds,
    [property: JsonRequired] DiscoveredTopic[]? Discovered,
    [property: JsonPropertyName("source_refs")] Dictionary<string, SourceReference[]>? MatchedReferences);

public sealed class StructuredStreamParser
{
    public const int Version = 1;
    public const int DefaultMaximumOutputBytes = 256 * 1024;

    private enum Marker
    {
        Overview = (int)TeachingSection.Overview,
        Syntax = (int)TeachingSection.Syntax,
        Topics = (int)TeachingSection.Topics,
        FollowUp = (int)TeachingSection.FollowUp,
        Warnings = (int)TeachingSection.Warnings,
        Lesson,
        Body,
        EndLesson,
        End
    }
    private enum LessonPhase { None, Header, BodyMarker, Body }

    private static readonly string[] Tags =
    [
        "<<<OVERVIEW>>>", "<<<SYNTAX>>>", "<<<TOPICS>>>", "<<<FOLLOWUP>>>", "<<<WARNINGS>>>",
        "<<<LESSON>>>", "<<<BODY>>>", "<<<END_LESSON>>>", "<<<END>>>"
    ];

    private readonly TeachingPrompt _prompt;
    private readonly SourceMap _sourceMap;
    private readonly int _maximumOutputBytes;
    private readonly StringBuilder _line = new();
    private readonly StringBuilder _overview = new();
    private readonly StringBuilder _followUp = new();
    private readonly StringBuilder _warnings = new();
    private readonly StringBuilder _fallback = new();
    private readonly StringBuilder _lessonBody = new();
    private readonly StringBuilder _topicsJson = new();
    private readonly List<Lesson> _lessons = [];
    private readonly HashSet<string> _lessonIds = new(StringComparer.Ordinal);
    private readonly List<TeachingSection> _completed = [];

    private TeachingSection? _section;
    private LessonPhase _lessonPhase;
    private Lesson? _lesson;
    private TopicMatches? _topics;
    private (char Symbol, int Width)? _fence;
    private int _lineContentStart = -1;
    private int _lineContentEnd;
    private bool _streamingLine;
    private char? _pendingHighSurrogate;
    private int _outputBytes;
    private bool _seenTag;
    private bool _hasProtocolError;
    private bool _stopped;
    private bool _ended;
    private TeachingResult? _finished;

    public StructuredStreamParser(TeachingPrompt prompt, string source, int maximumOutputBytes = DefaultMaximumOutputBytes)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(maximumOutputBytes);
        _prompt = prompt;
        _sourceMap = new SourceMap(source);
        _maximumOutputBytes = maximumOutputBytes;
    }

    public bool ExceededLimit { get; private set; }

    public IReadOnlyList<TeachingStreamEvent> Feed(string chunk)
    {
        if (_finished is not null || ExceededLimit || _stopped || chunk.Length == 0)
            return [];

        if (_pendingHighSurrogate is char high)
            chunk = high + chunk;
        _pendingHighSurrogate = null;
        if (char.IsHighSurrogate(chunk[^1]))
        {
            _pendingHighSurrogate = chunk[^1];
            chunk = chunk[..^1];
        }

        List<TeachingStreamEvent> events = [];
        Consume(chunk, events);
        return events;
    }

    public TeachingResult Snapshot() => _finished ?? new TeachingResult
    {
        Overview = _overview.ToString(),
        FollowUp = _followUp.ToString(),
        Warnings = _warnings.ToString(),
        Lessons = [.. _lessons],
        Topics = _topics,
        CompletedSections = [.. _completed]
    };

    public TeachingResult Finish(bool providerCompleted) => Finish(providerCompleted, out _);

    public TeachingResult Finish(bool providerCompleted, out IReadOnlyList<TeachingStreamEvent> events)
    {
        List<TeachingStreamEvent> terminalEvents = [];
        events = terminalEvents;
        if (_finished is not null)
            return _finished;

        if (_pendingHighSurrogate is not null && !ExceededLimit && !_stopped)
            Consume("\uFFFD", terminalEvents);
        if (!ExceededLimit && !_stopped && _line.Length > 0)
            CompleteLine(_line.ToString(), terminalEvents);
        if (!_ended && _section == TeachingSection.Topics && _lessonPhase == LessonPhase.None)
            CompleteTopics(terminalEvents);

        var result = Snapshot();
        var fallback = _fallback.ToString();
        if (!_seenTag && !_hasProtocolError && !string.IsNullOrWhiteSpace(fallback))
        {
            return _finished = result with
            {
                MarkdownFallback = fallback,
                Status = providerCompleted ? TeachingStatus.Unstructured : TeachingStatus.Partial
            };
        }

        var structured = providerCompleted && !ExceededLimit && !_hasProtocolError && _ended &&
            _prompt.RequestedSections.Where(section => section != TeachingSection.Warnings).All(_completed.Contains);
        var hasContent = result.Lessons.Length > 0 || result.Topics is not null ||
            !string.IsNullOrWhiteSpace(result.Overview) || !string.IsNullOrWhiteSpace(result.FollowUp) ||
            !string.IsNullOrWhiteSpace(result.Warnings);
        return _finished = result with
        {
            Status = structured ? TeachingStatus.Structured : hasContent ? TeachingStatus.Partial : TeachingStatus.Invalid
        };
    }

    private void Consume(string chunk, List<TeachingStreamEvent> events)
    {
        var remaining = _maximumOutputBytes - _outputBytes;
        var bytes = Encoding.UTF8.GetByteCount(chunk);
        if (bytes > remaining)
        {
            ExceededLimit = true;
            var length = 0;
            foreach (var rune in chunk.EnumerateRunes())
            {
                if (rune.Utf8SequenceLength > remaining)
                    break;
                remaining -= rune.Utf8SequenceLength;
                length += rune.Utf16SequenceLength;
            }
            chunk = chunk[..length];
        }
        else
        {
            _outputBytes += bytes;
        }

        var rest = chunk.AsSpan();
        while (!rest.IsEmpty && !_stopped)
        {
            var newline = rest.IndexOf('\n');
            var part = newline < 0 ? rest : rest[..(newline + 1)];
            if (_streamingLine)
            {
                EmitText(part.ToString(), events);
            }
            else
            {
                var content = part.Trim();
                if (!content.IsEmpty)
                {
                    var offset = _line.Length + part.Length - part.TrimStart().Length;
                    if (_lineContentStart < 0)
                        _lineContentStart = offset;
                    _lineContentEnd = offset + content.Length;
                }
                _line.Append(part);
                if (newline >= 0)
                {
                    CompleteLine(_line.ToString(), events);
                    ClearLine();
                }
                else if (IsTextSection && !MayNeedWholeLine())
                {
                    EmitText(_line.ToString(), events);
                    ClearLine();
                    _streamingLine = true;
                }
            }
            if (newline < 0)
                break;
            _streamingLine = false;
            rest = rest[(newline + 1)..];
        }
    }

    private bool IsTextSection => !_ended && (_lessonPhase == LessonPhase.Body ||
        (_lessonPhase == LessonPhase.None && _section is null or TeachingSection.Overview or TeachingSection.FollowUp or TeachingSection.Warnings));

    private bool MayNeedWholeLine()
    {
        if (_lineContentStart < 0)
            return true;

        var start = _lineContentStart;
        var first = _line[start];
        if (first is ('`' or '~') && start <= 3)
            return true;

        if (_fence is not null && first != '\\')
            return false;
        if (first == '\\')
            start++;
        var length = _lineContentEnd - start;
        foreach (var tag in Tags)
        {
            if (length > tag.Length)
                continue;
            var index = 0;
            while (index < length && _line[start + index] == tag[index])
                index++;
            if (index == length)
                return true;
        }
        return false;
    }

    private void ClearLine()
    {
        _line.Clear();
        _lineContentStart = -1;
        _lineContentEnd = 0;
    }

    private void CompleteLine(string line, List<TeachingStreamEvent> events)
    {
        var trimmed = line.AsSpan().Trim();
        if (_fence is null && ReadMarker(trimmed) is Marker marker)
        {
            AcceptMarker(marker, events);
            return;
        }
        if (_fence is null && IsIncompleteMarker(trimmed))
        {
            _hasProtocolError = true;
            return;
        }

        if (_lessonPhase == LessonPhase.Header)
        {
            if (trimmed.IsEmpty)
                return;
            ReadLessonHeader(trimmed);
            _lessonPhase = LessonPhase.BodyMarker;
        }
        else if (IsTextSection)
        {
            if (trimmed.Length > 0 && trimmed[0] == '\\' && ReadMarker(trimmed[1..]) is not null)
                line = line.Remove(line.Length - line.AsSpan().TrimStart().Length, 1);
            UpdateFence(line.AsSpan().TrimEnd());
            EmitText(line, events);
        }
        else if (_section == TeachingSection.Topics && !_ended)
        {
            _topicsJson.Append(line);
        }
        else if (!trimmed.IsEmpty)
        {
            RejectProtocol();
        }
    }

    private static Marker? ReadMarker(ReadOnlySpan<char> content)
    {
        for (var index = 0; index < Tags.Length; index++)
            if (content.SequenceEqual(Tags[index]))
                return (Marker)index;
        return null;
    }

    private static bool IsIncompleteMarker(ReadOnlySpan<char> content)
    {
        if (!content.IsEmpty && content[0] == '\\')
            content = content[1..];
        if (!content.StartsWith("<<<", StringComparison.Ordinal))
            return false;
        foreach (var tag in Tags)
            if (content.Length < tag.Length && tag.AsSpan().StartsWith(content, StringComparison.Ordinal))
                return true;
        return false;
    }

    private void AcceptMarker(Marker marker, List<TeachingStreamEvent> events)
    {
        if (!_seenTag)
        {
            _seenTag = true;
            _hasProtocolError |= !string.IsNullOrWhiteSpace(_fallback.ToString());
            _fallback.Clear();
        }
        if (_ended)
        {
            RejectProtocol();
            return;
        }

        switch (marker)
        {
            case Marker.Lesson when _section == TeachingSection.Syntax && _lessonPhase == LessonPhase.None:
                _lessonPhase = LessonPhase.Header;
                return;
            case Marker.Body when _lessonPhase == LessonPhase.BodyMarker:
                _lessonPhase = LessonPhase.Body;
                if (_lesson is not null)
                    events.Add(new TeachingStreamEvent.LessonStarted(_lesson));
                return;
            case Marker.EndLesson when _lessonPhase == LessonPhase.Body:
                CompleteLesson();
                return;
        }

        if (_lessonPhase != LessonPhase.None)
        {
            RejectProtocol();
            return;
        }
        if (marker == Marker.End)
        {
            CompleteSection(events);
            _ended = true;
            return;
        }
        if (marker > Marker.Warnings)
        {
            RejectProtocol();
            return;
        }

        var section = (TeachingSection)marker;
        if ((_section is TeachingSection current && section <= current) ||
            (section == TeachingSection.Topics && _section != TeachingSection.Syntax) ||
            (section != TeachingSection.Warnings && !_prompt.RequestedSections.Contains(section)))
        {
            RejectProtocol();
            return;
        }

        CompleteSection(events);
        _section = section;
    }

    private void RejectProtocol()
    {
        _hasProtocolError = true;
        _stopped = true;
    }

    private void ReadLessonHeader(ReadOnlySpan<char> content)
    {
        ProtocolLessonHeader? header;
        try
        {
            header = JsonSerializer.Deserialize(content, CabyJsonContext.Default.ProtocolLessonHeader);
        }
        catch (JsonException)
        {
            _hasProtocolError = true;
            return;
        }

        if (header is not { TopicId: { Length: > 0 } id, Depth: TeachingDepth.Full or TeachingDepth.Brief, SourceRefs: { } references } ||
            !ValidReferences(references) || !_prompt.FamiliarityByTopicId.ContainsKey(id))
        {
            _hasProtocolError = true;
            return;
        }

        var depth = _prompt.DepthForTopic(id);
        if (depth is not (TeachingDepth.Full or TeachingDepth.Brief))
            return;
        if (!_lessonIds.Add(id))
        {
            _hasProtocolError = true;
            return;
        }

        _lesson = new Lesson { TopicId = id, Depth = depth.Value, SourceRefs = references, Spans = Locate(references), Title = header.Title };
    }

    private void CompleteLesson()
    {
        if (_lesson is not null)
        {
            var body = _lessonBody.ToString();
            if (string.IsNullOrWhiteSpace(body))
                _hasProtocolError = true;
            else
                _lessons.Add(_lesson with { Body = body });
        }

        _lesson = null;
        _lessonBody.Clear();
        _lessonPhase = LessonPhase.None;
    }

    private void CompleteSection(List<TeachingStreamEvent> events)
    {
        switch (_section)
        {
            case TeachingSection.Overview: CompleteText(TeachingSection.Overview, _overview, events); break;
            case TeachingSection.FollowUp: CompleteText(TeachingSection.FollowUp, _followUp, events); break;
            case TeachingSection.Warnings: CompleteText(TeachingSection.Warnings, _warnings, events); break;
            case TeachingSection.Syntax: RecordCompletion(TeachingSection.Syntax, events); break;
            case TeachingSection.Topics: CompleteTopics(events); break;
        }
    }

    private void CompleteText(TeachingSection section, StringBuilder text, List<TeachingStreamEvent> events)
    {
        if (string.IsNullOrWhiteSpace(text.ToString()))
            _hasProtocolError = true;
        else
            RecordCompletion(section, events);
    }

    private void CompleteTopics(List<TeachingStreamEvent> events)
    {
        ProtocolTopics? topics;
        try
        {
            topics = JsonSerializer.Deserialize(_topicsJson.ToString(), CabyJsonContext.Default.ProtocolTopics);
        }
        catch (JsonException)
        {
            _hasProtocolError = true;
            return;
        }

        if (topics is not { MatchedIds: { } matched, Discovered: { } discovered } ||
            discovered.Any(item => item is null || string.IsNullOrWhiteSpace(item.CandidateId) ||
                string.IsNullOrWhiteSpace(item.Track) || string.IsNullOrWhiteSpace(item.Name) ||
                item.Aliases is null || item.Aliases.Any(alias => alias is null) || !ValidReferences(item.SourceRefs)) ||
            (topics.MatchedReferences is { } refs && refs.Values.Any(references => !ValidReferences(references))))
        {
            _hasProtocolError = true;
            return;
        }

        var matchedReferences = topics.MatchedReferences?
            .Where(pair => _prompt.FamiliarityByTopicId.ContainsKey(pair.Key))
            .ToDictionary(StringComparer.Ordinal);
        _topics = new TopicMatches
        {
            MatchedIds = matched.Where(id => id is not null && _prompt.FamiliarityByTopicId.ContainsKey(id))
                .Distinct(StringComparer.Ordinal).ToArray(),
            Discovered = discovered,
            MatchedReferences = matchedReferences
        };
        if (matchedReferences is not null)
        {
            for (var index = 0; index < _lessons.Count; index++)
            {
                var lesson = _lessons[index];
                if (lesson.Spans.Length != 0 || !matchedReferences.TryGetValue(lesson.TopicId, out var references))
                    continue;
                var spans = Locate(references);
                if (spans.Length == 0)
                    continue;
                _lessons[index] = lesson with { Spans = spans };
                events.Add(new TeachingStreamEvent.LessonLocated(lesson.TopicId, spans));
            }
        }

        events.Add(new TeachingStreamEvent.TopicsReceived(_topics));
        RecordCompletion(TeachingSection.Topics, events);
    }

    private static bool ValidReferences(SourceReference[]? references) =>
        references is not null && references.All(reference => reference is not null && !string.IsNullOrEmpty(reference.Quote));

    private SourceSpan[] Locate(SourceReference[] references) =>
        references.Select(_sourceMap.Resolve).Where(span => span.HasValue).Select(span => span.GetValueOrDefault())
            .Distinct().OrderBy(span => span.Location).ToArray();

    private void RecordCompletion(TeachingSection section, List<TeachingStreamEvent> events)
    {
        _completed.Add(section);
        events.Add(new TeachingStreamEvent.SectionCompleted(section));
    }

    private void UpdateFence(ReadOnlySpan<char> line)
    {
        var trimmed = line.TrimStart(' ');
        if (line.Length - trimmed.Length > 3 || trimmed.IsEmpty || trimmed[0] is not ('`' or '~'))
            return;
        var symbol = trimmed[0];
        var suffix = trimmed.TrimStart(symbol);
        var width = trimmed.Length - suffix.Length;
        if (_fence is { } opening)
        {
            if (symbol == opening.Symbol && width >= opening.Width && suffix.Trim().IsEmpty)
                _fence = null;
        }
        else if (width >= 3 && (symbol == '~' || !suffix.Contains('`')))
        {
            _fence = (symbol, width);
        }
    }

    private void EmitText(string text, List<TeachingStreamEvent> events)
    {
        switch (_section)
        {
            case null: _fallback.Append(text); return;
            case TeachingSection.Overview: _overview.Append(text); break;
            case TeachingSection.FollowUp: _followUp.Append(text); break;
            case TeachingSection.Warnings: _warnings.Append(text); break;
            case TeachingSection.Syntax when _lesson is not null: _lessonBody.Append(text); break;
            default: return;
        }

        events.Add(new TeachingStreamEvent.TextDelta(_section.Value, _lesson?.TopicId, text));
    }
}
