using CabyCore.Domain;
using CabyCore.Models;
using Xunit;

namespace CabyCore.Tests;

public sealed class TeachingResultTests
{
    [Fact]
    public void AppliesDeltasAndOnlyProjectsCompleteStructuredPartitions()
    {
        var span = new SourceSpan(2, 3, 1, 1);
        var result = new TeachingResult()
            .Apply(new TeachingStreamEvent.LessonStarted(new Lesson { TopicId = "test" }))
            .Apply(new TeachingStreamEvent.TextDelta(TeachingSection.Syntax, "test", "第一句"))
            .Apply(new TeachingStreamEvent.TextDelta(TeachingSection.Syntax, "test", "第二句"))
            .Apply(new TeachingStreamEvent.LessonLocated("test", [span]))
            .Apply(new TeachingStreamEvent.TopicsReceived(new TopicMatches { MatchedIds = ["test"] }))
            .Apply(new TeachingStreamEvent.SectionCompleted(TeachingSection.Syntax));

        Assert.Null(result.Partition(TeachingPartition.Syntax));
        result = result.Apply(new TeachingStreamEvent.SectionCompleted(TeachingSection.Topics));
        Assert.Null(result.Partition(TeachingPartition.Syntax));
        var complete = (result with { Status = TeachingStatus.Structured }).Partition(TeachingPartition.Syntax);
        Assert.NotNull(complete);
        var lesson = Assert.Single(complete.Lessons);
        Assert.Equal("第一句第二句", lesson.Body);
        Assert.Equal(span, Assert.Single(lesson.Spans));
        Assert.Null(complete.Partition(TeachingPartition.Overview));

        var overview = new TeachingResult
        {
            Overview = "摘要", Status = TeachingStatus.Structured, CompletedSections = [TeachingSection.Overview]
        };
        var merged = overview.Merge(complete);
        Assert.Equal("摘要", merged.Overview);
        Assert.Equal("test", Assert.Single(merged.Lessons).TopicId);
        Assert.Equal(3, merged.CompletedSections.Length);
        Assert.Equal(TeachingStatus.Partial, overview.Merge(result).Status);
        var fallback = overview.Merge(new TeachingResult { Status = TeachingStatus.Unstructured, MarkdownFallback = "模型正文" });
        Assert.Equal(TeachingStatus.Unstructured, fallback.Status);
        Assert.Equal("模型正文", fallback.MarkdownFallback);
        Assert.Equal("摘要", fallback.Overview);
    }
}
