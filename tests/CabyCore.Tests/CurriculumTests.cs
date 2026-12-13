using CabyCore.Domain;
using CabyCore.Models;
using Xunit;

namespace CabyCore.Tests;

public sealed class CurriculumTests
{
    [Fact]
    public void LoadsBundledCatalogAndProvidersWithExactFieldNames()
    {
        var catalog = Curriculum.LoadBundled();
        Assert.Equal(13, catalog.Tracks.Length);
        Assert.Equal(315, catalog.Topics.Length);
        Assert.Equal(Curriculum.BundledVersion, catalog.Version);
        Assert.Contains("concept.collections", catalog.DefaultSyncConceptIds);
        var topic = catalog.FindTopic(" FUNCTION PROTOTYPE ", "c-cpp");
        Assert.NotNull(topic);
        Assert.Equal("c-cpp", topic.TrackId);
        Assert.Equal("c-cpp.function", topic.ParentId);
        Assert.Equal("concept.function", topic.ConceptId);
        Assert.Equal("c", topic.Dialect);
        Assert.True(topic.IsBasic);
        Assert.Equal(CurriculumOrigin.BuiltIn, topic.Origin);
        var rule = Assert.Single(catalog.InheritanceRules, r => r.SourceTrackId == "typescript");
        Assert.Equal("javascript", rule.TargetTrackId);
        Assert.True(rule.IsEnabled);
        Assert.Contains("concept.js_optional_chain", rule.AllowedConceptIds);
        new MasteryResolver(catalog).Validate();

        var presets = ProviderPreset.LoadBundled();
        Assert.Equal(7, presets.Length);
        var anthropic = Assert.Single(presets, p => p.Id == "anthropic");
        Assert.Equal(ProviderProtocol.Anthropic, anthropic.ProtocolKind);
        var openAi = Assert.Single(presets, p => p.Id == "openai");
        Assert.Equal(ProviderProtocol.OpenAICompatible, openAi.ProtocolKind);
        Assert.Equal("https://api.openai.com/v1", openAi.BaseUrl);
        Assert.Equal("gpt-4.1-mini", openAi.ModelId);
        Assert.Contains(openAi.ModelId, openAi.SuggestedModels);
        Assert.Equal(1, openAi.Version);
        Assert.True(openAi.RequiresKey);
        Assert.False(Assert.Single(presets, p => p.Id == "ollama").RequiresKey);
        var firstProfile = openAi.CreateProfile();
        Assert.NotEqual(firstProfile.Id, openAi.CreateProfile().Id);
        Assert.Equal(ThinkingEffort.Low, firstProfile.ThinkingEffort);
        Assert.Equal(45, firstProfile.TimeoutSeconds);
    }

    [Fact]
    public void CustomCatalogCopiesTemplateAndCollectsCandidatesByNormalizedAlias()
    {
        var catalog = Curriculum.LoadBundled().AddCustomTrack(new Track("sql", "SQL"), copyGeneralTopics: true);
        Assert.Equal(catalog.TopicsForBatch("general").Length, catalog.TopicsForBatch("sql").Length);
        Assert.All(catalog.TopicsForBatch("sql").Where(t => t.ParentId is not null),
            t => Assert.Contains(catalog.Topics, p => p.Id == t.ParentId && p.TrackId == "sql"));
        var candidate = new DiscoveredTopic { Track = "SQL", CandidateId = "untrusted", Name = "公共表达式", Aliases = ["CTE"] };
        var first = catalog.CollectDiscoveredTopic(candidate);
        var second = first.Catalog.CollectDiscoveredTopic(candidate with { Name = " ｃｔｅ ", CandidateId = "another" });
        Assert.NotEqual("untrusted", first.Topic.Id);
        Assert.Equal(first.Topic.Id, second.Topic.Id);
        Assert.Same(first.Catalog, second.Catalog);
    }

    [Fact]
    public void OnboardingPreservesIntermediateStatesAndConcurrentChanges()
    {
        var initial = new KnowledgeData
        {
            Catalog = Curriculum.LoadBundled(),
            Mastery =
            [
                new("python.conditional", MasteryState.Understood),
                new("python.loop", MasteryState.Familiar),
                new("python.function", MasteryState.DirectMastered)
            ]
        };
        var current = initial with { Learner = new LearnerProfile { PrimaryTrackIds = ["rust"] } };
        var choices = new LearnerProfile { PrimaryTrackIds = ["python"] };
        var applied = current.ApplyOnboardingChoices(choices, ["python.loop"], initial);
        Assert.Equal(["python", "rust"], applied.Learner.PrimaryTrackIds);
        Assert.Equal(MasteryState.Understood, applied.Mastery.Single(record => record.TopicId == "python.conditional").State);
        Assert.Equal(MasteryState.DirectMastered, applied.Mastery.Single(record => record.TopicId == "python.loop").State);
        Assert.DoesNotContain(applied.Mastery, record => record.TopicId == "python.function");
        Assert.Equal(MasteryState.Familiar,
            current.ApplyOnboardingChoices(choices, [], initial).Mastery.Single(record => record.TopicId == "python.loop").State);
    }
}
