using CabyCore.Domain;
using CabyCore.Models;
using Xunit;

namespace CabyCore.Tests;

public sealed class TeachingNavigationTests
{
    [Fact]
    public void UniqueMatchOpensCardAndOverlappingMatchLeavesCandidates()
    {
        var assignment = new SourceSpan(2, 5, 1, 1);
        var expression = new SourceSpan(4, 2, 1, 1);
        Lesson[] lessons =
        [
            new() { TopicId = "assignment", Depth = TeachingDepth.Full, Spans = [assignment] },
            new() { TopicId = "expression", Depth = TeachingDepth.Full, Spans = [expression] }
        ];
        var navigation = new TeachingNavigation();
        navigation.SetCollapsed("assignment", true);
        navigation.SetCollapsed("expression", true);

        Assert.Equal("assignment", navigation.SelectSource(2, null, lessons));
        Assert.False(navigation.IsCollapsed("assignment"));
        Assert.Equal(new TextRange(2, 5), Assert.Single(navigation.HighlightedRanges(null)));

        Assert.Null(navigation.SelectSource(4, null, lessons));
        Assert.Equal(new[] { "assignment", "expression" }, navigation.SelectedTopicIds);
        Assert.Equal("assignment", navigation.CardTopicId);
        Assert.True(navigation.IsCollapsed("expression"));
        Assert.Empty(navigation.SelectedSpans);

        navigation.Locate("expression", lessons);
        Assert.Equal("expression", navigation.CardTopicId);
        Assert.False(navigation.IsCollapsed("expression"));
        Assert.Equal(expression, Assert.Single(navigation.SelectedSpans));
        Assert.Null(navigation.SelectSource(7, null, lessons));
        Assert.Empty(navigation.SelectedTopicIds);
    }

    [Fact]
    public void PagingTracksTopicIdAcrossReorderingAndKeepsSourceHighlight()
    {
        var span = new SourceSpan(0, 3, 1, 1);
        Lesson[] lessons =
        [
            new() { TopicId = "one", Spans = [span] },
            new() { TopicId = "two" },
            new() { TopicId = "three" }
        ];
        var navigation = new TeachingNavigation();
        Assert.Null(navigation.CardIndex([]));
        Assert.False(navigation.MoveCard(1, []));

        navigation.Locate("one", lessons);
        Assert.True(navigation.MoveCard(1, lessons));
        Assert.Equal("two", navigation.CardTopicId);
        Assert.Equal(2, navigation.CardIndex([lessons[2], lessons[0], lessons[1]]));

        navigation.MoveCard(int.MaxValue, lessons);
        Assert.Equal("two", navigation.CardTopicId);
        Assert.Equal(span, Assert.Single(navigation.SelectedSpans));
    }

    [Fact]
    public void AnnotatedClicksMapToUtf16SourceAndIgnoreInsertedComments()
    {
        const string source = "name = '猫🙂'\nprint(name)";
        var span = new SourceMap(source).Resolve(new SourceReference("print(name)"));
        Assert.NotNull(span);
        Lesson[] lessons =
        [
            new() { TopicId = "call", Depth = TeachingDepth.Full, Spans = [span.Value], Body = "调用 print。" }
        ];
        var annotation = AnnotationComposer.Compose(source, SnippetLanguage.Python, TeachingMode.SyntaxOnly,
            new TeachingResult
            {
                Lessons = lessons, Status = TeachingStatus.Structured, CompletedSections = [TeachingSection.Syntax]
            });
        int displayCall = annotation.Text.IndexOf("print(name)", StringComparison.Ordinal);
        int displayComment = annotation.Text.IndexOf("调用 print。", StringComparison.Ordinal);
        Assert.True(displayComment >= 0);
        var navigation = new TeachingNavigation();

        Assert.Equal("call", navigation.SelectSource(displayCall, annotation, lessons));
        Assert.Equal(new TextRange(displayCall, "print(name)".Length), Assert.Single(navigation.HighlightedRanges(annotation)));
        Assert.Null(navigation.SelectSource(displayComment, annotation, lessons));
        Assert.Equal("call", Assert.Single(navigation.SelectedTopicIds));
    }
}
