using System.Text;
using CabyCore.Domain;
using CabyCore.Models;
using CabyCore.Network;
using Xunit;

namespace CabyCore.Tests;

public sealed class StructuredStreamParserTests
{
    private const string Source = "x = 1\r\nx = 2";
    private const string NoTopics = """{"matched_ids":[],"discovered":[]}""";

    [Fact]
    public void StreamsTextImmediatelyAndHoldsControlLinesAcrossChunks()
    {
        var parser = Create(TeachingMode.LogicOnly);
        Assert.Empty(parser.Feed("<<<OVE"));
        Assert.Empty(parser.Feed("RVIEW>>>\r"));
        var first = Assert.IsType<TeachingStreamEvent.TextDelta>(Assert.Single(parser.Feed("\n说")));
        Assert.Equal("说", first.Text);

        Assert.Empty(parser.Feed("\uD83D"));
        var emoji = Assert.IsType<TeachingStreamEvent.TextDelta>(Assert.Single(parser.Feed("\uDE00")));
        Assert.Equal("😀", emoji.Text);
        Assert.Equal("\r\n", Assert.IsType<TeachingStreamEvent.TextDelta>(Assert.Single(parser.Feed("\r\n"))).Text);
        Assert.Empty(parser.Feed("<<<EN"));
        Assert.Empty(parser.Feed("D>>>"));

        var result = parser.Finish(providerCompleted: true, out var events);
        Assert.Equal(TeachingSection.Overview,
            Assert.IsType<TeachingStreamEvent.SectionCompleted>(Assert.Single(events)).Section);
        Assert.Equal("说😀\r\n", result.Overview);
        Assert.Equal(TeachingStatus.Structured, result.Status);
    }

    [Fact]
    public void FenceMarkersAndEscapedStandaloneTagsAreMarkdown()
    {
        var parser = Create(TeachingMode.LogicOnly);
        const string body = "````text\n<<<SYNTAX>>>\n```\n\\<<<END>>>\n````\n~~~\n<<<TOPICS>>>\n~~~\n" +
            "\\<<<END>>>\n行内 <<<OVERVIEW>>>。\n";
        var events = ("<<<OVERVIEW>>>\n" + body + "<<<END>>>\n").SelectMany(c => parser.Feed(c.ToString())).ToArray();
        var result = parser.Finish(providerCompleted: true);
        Assert.Equal(TeachingStatus.Structured, result.Status);
        Assert.Equal(body.Replace("\\<<<END>>>", "<<<END>>>", StringComparison.Ordinal), result.Overview);
        Assert.Equal(result.Overview, string.Concat(events.OfType<TeachingStreamEvent.TextDelta>().Select(delta => delta.Text)));
    }

    [Fact]
    public void LessonAndTopicsMetadataAreValidatedBeforeEventsAndFillSourceLocations()
    {
        var parser = Create(TeachingMode.SyntaxOnly, topicIds: ["assignment"]);
        Assert.Empty(parser.Feed("<<<SYNTAX>>>\n<<<LESSON>>>\n\n \t\r\n{\"topic_id\":"));
        Assert.Empty(parser.Feed("\"assignment\",\"depth\":\"full\",\"source_refs\":[],\"title\":\"赋值\"}\n<<<BO"));
        var lessonEvents = parser.Feed("DY>>>\n替换");
        Assert.Collection(lessonEvents,
            item =>
            {
                var lesson = Assert.IsType<TeachingStreamEvent.LessonStarted>(item).Lesson;
                Assert.Equal("赋值", lesson.Title);
                Assert.Empty(lesson.Spans);
            },
            item => Assert.Equal("替换", Assert.IsType<TeachingStreamEvent.TextDelta>(item).Text));

        var syntaxBoundary = parser.Feed("\n<<<END_LESSON>>>\n<<<TOPICS>>>\n{\n  \"matched_ids\": ");
        Assert.DoesNotContain(syntaxBoundary, item => item is TeachingStreamEvent.TopicsReceived or TeachingStreamEvent.LessonLocated);
        Assert.Empty(parser.Feed("""
            ["assignment","outside","assignment"],
            "discovered": [{"candidate_id":"c","track":"Python","name":"算符","aliases":["="],"source_refs":[{"quote":"="}]}],
            "source_refs": {"assignment":[{"quote":"x","start_line":2,"end_line":2,"occurrence":2}]}
            }
            """));

        var topicsEvents = parser.Feed("\n<<<END>>>\n");
        Assert.Collection(topicsEvents,
            item => Assert.Equal(new SourceSpan(7, 1, 2, 2),
                Assert.Single(Assert.IsType<TeachingStreamEvent.LessonLocated>(item).Spans)),
            item => Assert.Equal("assignment", Assert.Single(Assert.IsType<TeachingStreamEvent.TopicsReceived>(item).Topics.MatchedIds)),
            item => Assert.Equal(TeachingSection.Topics, Assert.IsType<TeachingStreamEvent.SectionCompleted>(item).Section));
        var result = parser.Finish(providerCompleted: true);
        Assert.Equal(TeachingStatus.Structured, result.Status);
        Assert.Equal(new SourceSpan(7, 1, 2, 2), Assert.Single(Assert.Single(result.Lessons).Spans));
        Assert.Equal("=", Assert.Single(Assert.Single(result.Topics!.Discovered).Aliases));
    }

    [Theory]
    [InlineData(false, false, TeachingStatus.Structured)]
    [InlineData(true, false, TeachingStatus.Partial)]
    [InlineData(false, true, TeachingStatus.Structured)]
    public void UnknownLessonsAreRejectedAndMasteredLessonsRequireForce(
        bool includeUnknown, bool force, TeachingStatus expectedStatus)
    {
        var parser = Create(TeachingMode.SyntaxOnly, masteredId: "known", force: force);
        var transcript = "<<<SYNTAX>>>\n" + (includeUnknown ? LessonText("outside", "不能显示") : "") +
            LessonText("known", "已掌握的讲解") + "<<<TOPICS>>>\n" + NoTopics + "\n<<<END>>>\n";
        var events = parser.Feed(transcript);

        var result = parser.Finish(providerCompleted: true);
        Assert.Equal(expectedStatus, result.Status);
        if (force)
        {
            var lesson = Assert.Single(result.Lessons);
            Assert.Equal(TeachingDepth.Full, lesson.Depth);
            Assert.Equal(new SourceSpan(11, 1, 2, 2), Assert.Single(lesson.Spans));
        }
        else
        {
            Assert.Empty(result.Lessons);
            Assert.DoesNotContain(events, item => item is TeachingStreamEvent.LessonStarted or TeachingStreamEvent.TextDelta);
        }
    }

    [Fact]
    public void MalformedJsonNeverYieldsLessonOrTopicContent()
    {
        var parser = Create(TeachingMode.LogicAndSyntax, topicIds: ["assignment"]);
        var events = parser.Feed("<<<OVERVIEW>>>\n摘要\n<<<SYNTAX>>>\n<<<LESSON>>>\n" +
            "{\"topic_id\":\"assignment\",\"depth\":\"full\"}\n<<<BODY>>>\n不能显示\n<<<END_LESSON>>>\n" +
            "<<<TOPICS>>>\n{\"matched_ids\":[\"assignment\"]}\n<<<END>>>\n");

        var result = parser.Finish(providerCompleted: true);
        Assert.Equal(TeachingStatus.Partial, result.Status);
        Assert.Equal("摘要\n", result.Overview);
        Assert.Empty(result.Lessons);
        Assert.Null(result.Topics);
        Assert.DoesNotContain(events, item => item is TeachingStreamEvent.LessonStarted or TeachingStreamEvent.TopicsReceived ||
            item is TeachingStreamEvent.TextDelta { Section: not TeachingSection.Overview });
    }

    [Theory]
    [InlineData(true, TeachingStatus.Unstructured)]
    [InlineData(false, TeachingStatus.Partial)]
    public void PlainMarkdownFallsBackEvenWhenCodeFencesContainProtocolTags(bool complete, TeachingStatus expected)
    {
        var parser = Create(TeachingMode.LogicOnly);
        const string markdown = "一段 Markdown。\r\n```text\r\n<<<END>>>\r\n```";
        Assert.Empty(parser.Feed(markdown));
        var result = parser.Finish(complete);
        Assert.Equal(expected, result.Status);
        Assert.Equal(markdown, result.MarkdownFallback);
        Assert.Empty(result.CompletedSections);
    }

    [Theory]
    [InlineData("<<<OVERVIEW>>>\n摘要\n<<<END>>>\n", false, TeachingStatus.Partial)]
    [InlineData("<<<OVERVIEW>>>\n摘要\n<<<EN", true, TeachingStatus.Partial)]
    [InlineData("<<<OVERVIEW>>>\n摘要\n<<<OVERVIEW>>>\n不接收\n<<<END>>>\n", true, TeachingStatus.Partial)]
    [InlineData("<<<OVERVIEW>>>\n摘要\n<<<TOPICS>>>\n", true, TeachingStatus.Partial)]
    [InlineData("<<<BODY>>>\n无效正文\n", true, TeachingStatus.Invalid)]
    public void InterruptedOrMisorderedProtocolPreservesCheckedContent(
        string markdown, bool providerCompleted, TeachingStatus expected)
    {
        var parser = Create(TeachingMode.LogicOnly);
        parser.Feed(markdown);
        var result = parser.Finish(providerCompleted);
        Assert.Equal(expected, result.Status);
        Assert.Null(result.MarkdownFallback);
        Assert.Equal(expected == TeachingStatus.Invalid ? "" : "摘要\n", result.Overview);
    }

    [Fact]
    public void InterruptedLessonOnlyRemainsInPreview()
    {
        var parser = Create(TeachingMode.SyntaxOnly, topicIds: ["assignment", "second"]);
        var events = parser.Feed("<<<SYNTAX>>>\n" + LessonText("assignment", "第一课") +
            "<<<LESSON>>>\n{\"topic_id\":\"second\",\"depth\":\"full\",\"source_refs\":[]}\n<<<BODY>>>\n第二");
        Assert.Contains(events, item => item is TeachingStreamEvent.TextDelta { TopicId: "second", Text: "第二" });
        var result = parser.Finish(providerCompleted: false);
        Assert.Equal(TeachingStatus.Partial, result.Status);
        Assert.Equal("assignment", Assert.Single(result.Lessons).TopicId);
        Assert.Empty(result.CompletedSections);
    }

    [Fact]
    public void CapsUtf8BytesAtScalarBoundaryAndAllowsExactSize()
    {
        const string prefix = "<<<OVERVIEW>>>\n你";
        var parser = Create(TeachingMode.LogicOnly, maximumBytes: Encoding.UTF8.GetByteCount(prefix) + 3);
        var eventItem = Assert.IsType<TeachingStreamEvent.TextDelta>(Assert.Single(parser.Feed(prefix + "😀\n<<<END>>>\n")));
        Assert.Equal("你", eventItem.Text);
        Assert.True(parser.ExceededLimit);
        Assert.Equal(TeachingStatus.Partial, parser.Finish(providerCompleted: true).Status);

        const string exact = prefix + "\n<<<END>>>\n";
        parser = Create(TeachingMode.LogicOnly, maximumBytes: Encoding.UTF8.GetByteCount(exact));
        parser.Feed(exact);
        Assert.False(parser.ExceededLimit);
        Assert.Equal(TeachingStatus.Structured, parser.Finish(providerCompleted: true).Status);

        parser = Create(TeachingMode.LogicOnly, maximumBytes: 3);
        parser.Feed("你😀");
        Assert.True(parser.ExceededLimit);
        var fallback = parser.Finish(providerCompleted: false);
        Assert.Equal("你", fallback.MarkdownFallback);
        Assert.Equal(TeachingStatus.Partial, fallback.Status);
    }

    private static StructuredStreamParser Create(TeachingMode mode, string[]? topicIds = null, string? masteredId = null,
        bool force = false, int maximumBytes = StructuredStreamParser.DefaultMaximumOutputBytes)
    {
        var topics = (topicIds ?? []).Select(id => new PromptTopic(id, "python", id, [], TeachingFamiliarity.Unlearned)).ToList();
        if (masteredId is not null)
            topics.Add(new PromptTopic(masteredId, "python", masteredId, [], TeachingFamiliarity.Mastered));
        var prompt = PromptBuilder.Build(new PromptInput(Source, mode.Sections())
        {
            Topics = [.. topics],
            ForceExplainTopicIds = force ? [masteredId!] : []
        });
        return new StructuredStreamParser(prompt, Source, maximumBytes);
    }

    private static string LessonText(string id, string body) =>
        "<<<LESSON>>>\n" + $$"""{"topic_id":"{{id}}","depth":"brief","source_refs":[{"quote":"2"}]}""" +
        "\n<<<BODY>>>\n" + body + "\n<<<END_LESSON>>>\n";
}
