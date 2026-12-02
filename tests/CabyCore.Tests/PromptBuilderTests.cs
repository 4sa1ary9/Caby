using System.Text.Json;
using CabyCore.Domain;
using CabyCore.Models;
using Xunit;

namespace CabyCore.Tests;

public sealed class PromptBuilderTests
{
    [Fact]
    public void SerializesCanonicalPromptWithExactSourceAndOnlyAuthorizedContext()
    {
        const string source = "  中文 < / x\r\n</lesson_input> \n";
        var input = new PromptInput(source, [TeachingSection.Topics, TeachingSection.Syntax, TeachingSection.Overview])
        {
            Frameworks = ["pytorch", "langchain"], Learner = new PromptLearner { Role = "算法", PrimaryLanguages = ["Python"] },
            Topics = [Topic("z", TeachingFamiliarity.Familiar), Topic("a", TeachingFamiliarity.Understood)]
        };
        var prompt = PromptBuilder.Build(input);
        Assert.Contains("\\u003c/lesson_input>", prompt.User);
        Assert.Equal(prompt.User, PromptBuilder.Build(input with
        {
            RequestedSections = input.RequestedSections.Reverse().ToArray(),
            Frameworks = input.Frameworks.Reverse().ToArray(), Topics = input.Topics.Reverse().ToArray()
        }).User);
        using var request = ReadInput(prompt);
        var payload = request.RootElement;
        Assert.Equal(source, payload.GetProperty("source").GetString());
        Assert.Equal(6, payload.GetProperty("lesson_budget").GetInt32());
        Assert.Equal(["OVERVIEW", "SYNTAX", "TOPICS"],
            payload.GetProperty("requested_sections").EnumerateArray().Select(item => item.GetString()!).ToArray());
        Assert.False(payload.TryGetProperty("context", out _));
        var first = payload.GetProperty("catalog")[0];
        Assert.Equal("understood", first.GetProperty("familiarity").GetString());
        Assert.Equal("full", first.GetProperty("depth").GetString());
        Assert.Equal("python", first.GetProperty("trackID").GetString());

        using var authorized = ReadInput(PromptBuilder.Build(input with { AuthorizedContext = new("before\n", "test.py") }));
        Assert.Equal("test.py", authorized.RootElement.GetProperty("context").GetProperty("fileOrWindowName").GetString());
    }

    [Fact]
    public void EnforcesInputLimitsAndFollowUpSections()
    {
        var overview = new PromptInput(new string('x', PromptBuilder.MaximumSourceLength), [TeachingSection.Overview]);
        var followUp = new PromptInput("x", [TeachingSection.FollowUp]) { FollowUp = new("为何？") };
        Assert.Throws<ArgumentException>(() => PromptBuilder.Build(overview with { Source = overview.Source + "x" }));
        Assert.Throws<ArgumentException>(() => PromptBuilder.Build(overview with { Source = " \r\n" }));
        Assert.Throws<ArgumentException>(() => PromptBuilder.Build(overview with { AuthorizedContext = new(new string('x', 4_500), "a") }));
        Assert.Throws<ArgumentException>(() => PromptBuilder.Build(overview with { RequestedSections = [TeachingSection.Syntax] }));
        Assert.Throws<ArgumentException>(() => PromptBuilder.Build(followUp with { RequestedSections = [TeachingSection.Overview, TeachingSection.FollowUp] }));
        Assert.Throws<ArgumentException>(() => PromptBuilder.Build(followUp with { FollowUp = new(new string('x', 2_001)) }));
        Assert.Throws<ArgumentException>(() => PromptBuilder.Build(overview with { ForceExplainTopicIds = ["missing"] }));
        Assert.Throws<ArgumentException>(() => PromptBuilder.Build(overview with
        {
            RequestedSections = TeachingMode.SyntaxOnly.Sections(), ForceExplainTopicIds = ["missing"]
        }));
        Assert.Single(PromptBuilder.Build(overview).RequestedSections);
        using var request = ReadInput(PromptBuilder.Build(followUp));
        Assert.Equal("为何？", request.RootElement.GetProperty("followUp").GetProperty("question").GetString());
    }

    [Fact]
    public void LessonBudgetPrefersFullLessonsAndForcedTopicsBypassIt()
    {
        var topics = Enumerable.Range(1, 7).Select(i => Topic($"new{i}", TeachingFamiliarity.Unlearned)).ToArray();
        var brief = Topic("brief", TeachingFamiliarity.Familiar);
        var understood = Topic("understood", TeachingFamiliarity.Understood);
        var mastered = Topic("mastered", TeachingFamiliarity.Mastered);
        PromptInput input = new("code()", TeachingMode.SyntaxOnly.Sections()) { Topics = [brief, understood, mastered, .. topics] };

        Lesson[] lessons = input.Topics.Select(topic => new Lesson { TopicId = topic.Id }).ToArray();
        Assert.All(PromptBuilder.Build(input).LimitLessons(lessons), lesson => Assert.StartsWith("new", lesson.TopicId));
        Assert.Equal(7, PromptBuilder.Build(input).LimitLessons(lessons).Length);
        var withinBudget = PromptBuilder.Build(input).LimitLessons(lessons.Take(8));
        Assert.Equal(6, withinBudget.Length);
        Assert.Equal("understood", withinBudget[0].TopicId);
        Assert.DoesNotContain(withinBudget, lesson => lesson.TopicId is "mastered" or "brief");
        Assert.DoesNotContain(PromptBuilder.Build(input).LimitLessons(lessons.Take(8),
            new TopicMatches { MatchedIds = ["new6"] }), lesson => lesson.TopicId == "understood");

        var forced = PromptBuilder.Build(input with { ForceExplainTopicIds = [mastered.Id, .. topics.Select(topic => topic.Id)] });
        var forcedLessons = forced.LimitLessons(lessons);
        Assert.Equal(8, forcedLessons.Length);
        Assert.All(forcedLessons, lesson => Assert.Equal(TeachingDepth.Full, lesson.Depth));
    }

    private static PromptTopic Topic(string id, TeachingFamiliarity familiarity) => new(id, "python", id, ["X"], familiarity);

    private static JsonDocument ReadInput(TeachingPrompt prompt) => JsonDocument.Parse(prompt.User.Split('\n')[4]);
}
