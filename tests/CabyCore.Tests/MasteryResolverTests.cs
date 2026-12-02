using CabyCore.Domain;
using Xunit;

namespace CabyCore.Tests;

public sealed class MasteryResolverTests
{
    private const string Concept = "concept.function";
    private const string SameSyntax = "concept.js_optional_chain";

    [Fact]
    public void DagRetainsPathsAndHonorsDisabledEdgesAndTeachingPolicies()
    {
        var catalog = Catalog() with
        {
            InheritanceRules = [Edge("a", "b"), Edge("b", "c"), Edge("d", "c"), Edge("c", "e", enabled: false)]
        };
        var records = new MasteryRecord[] { new("a", MasteryState.DirectMastered), new("d", MasteryState.DirectMastered) };
        var result = new MasteryResolver(catalog, records).Resolve();
        Assert.Equal(TeachingDepth.Skip, result["a"].Depth());
        Assert.Equal(ResolvedMasteryState.Inherited, result["c"].State);
        Assert.Equal(TeachingDepth.Brief, result["c"].Depth());
        Assert.Equal(TeachingDepth.Skip, result["c"].Depth(InheritancePolicy.SkipAll));
        Assert.Equal(TeachingFamiliarity.Familiar, result["c"].Familiarity());
        Assert.Equal(MasteryState.DirectMastered, result["c"].SelectedFamiliarity(InheritancePolicy.SkipAll));
        Assert.Collection(result["c"].Sources,
            source => Assert.Equal(["a", "b", "c"], source.TopicIds),
            source => Assert.Equal(["d", "c"], source.TopicIds));
        Assert.Equal(ResolvedMasteryState.Unknown, result["e"].State);
        Assert.Equal(ResolvedMasteryState.Unknown, result["c.unique"].State);
        Assert.Equal(ResolvedMasteryState.Unknown, result["framework"].State);

        var missingMiddle = catalog with { Topics = catalog.Topics.Where(t => t.Id != "b").ToArray() };
        Assert.Equal(ResolvedMasteryState.Unknown, new MasteryResolver(missingMiddle, records.Take(1)).Resolve()["c"].State);
    }

    [Theory]
    [InlineData(MasteryState.Understood, TeachingFamiliarity.Understood, TeachingDepth.Full)]
    [InlineData(MasteryState.Familiar, TeachingFamiliarity.Familiar, TeachingDepth.Brief)]
    [InlineData(MasteryState.OverrideUnmastered, TeachingFamiliarity.Unlearned, TeachingDepth.Full)]
    public void ExplicitStatesBlockTheirPathAndPreserveIndependentSources(MasteryState state,
        TeachingFamiliarity familiarity, TeachingDepth depth)
    {
        var catalog = Catalog() with { InheritanceRules = [Edge("a", "b"), Edge("b", "c"), Edge("d", "c")] };
        var resolver = new MasteryResolver(catalog, [new("a", MasteryState.DirectMastered), new("b", state), new("d", MasteryState.DirectMastered)]);
        var result = resolver.Resolve();
        Assert.Equal(depth, result["b"].Depth(InheritancePolicy.SkipAll));
        Assert.Equal(familiarity, result["b"].Familiarity());
        Assert.Empty(result["b"].Sources);
        Assert.Equal(["d", "c"], Assert.Single(result["c"].Sources).TopicIds);
        Assert.True(resolver.HasAutomaticMastery("b"));
    }

    [Fact]
    public void SyncStartsFromDirectMasteryAndCanFeedDag()
    {
        var catalog = Catalog() with { InheritanceRules = [Edge("b", "c"), Edge("d", "b")] };
        ConceptSyncGroup[] groups = [new(Concept, ["a", "b"]), new(Concept, ["c", "e"])];
        MasteryRecord[] direct = [new("a", MasteryState.DirectMastered), new("d", MasteryState.DirectMastered)];
        var resolved = new MasteryResolver(catalog, direct, syncGroups: groups, syncEnabled: true).Resolve();
        Assert.Equal(ResolvedMasteryState.Synchronized, resolved["b"].State);
        Assert.Contains(resolved["b"].Sources, source => source.Kind == MasterySourceKind.Inherited);
        Assert.Equal(2, resolved["c"].Sources.Length);
        Assert.Equal(ResolvedMasteryState.Unknown, resolved["e"].State);
        var viaDagOnly = new MasteryResolver(catalog, direct.Skip(1), syncGroups: groups, syncEnabled: true).Resolve();
        Assert.Equal(ResolvedMasteryState.Unknown, viaDagOnly["a"].State);
        var disabledSync = new MasteryResolver(catalog, direct.Take(1), syncGroups: groups).Resolve();
        Assert.Equal(ResolvedMasteryState.Unknown, disabledSync["b"].State);
        Assert.Equal(ResolvedMasteryState.Synchronized, new MasteryResolver(catalog, [new("b", MasteryState.DirectMastered)],
            syncGroups: groups, syncEnabled: true).Resolve()["a"].State);
    }

    [Fact]
    public void IdenticalSyntaxSkipsAndFrameworkConceptsCannotLeak()
    {
        var catalog = Catalog(SameSyntax) with { InheritanceRules = [Edge("a", "b", SameSyntax)] };
        var record = new MasteryRecord("a", MasteryState.DirectMastered);
        Assert.Equal(TeachingDepth.Skip, new MasteryResolver(catalog, [record]).Resolve()["b"].Depth());
        var onlyFramework = new MasteryResolver(catalog, [new("framework", MasteryState.DirectMastered)]).Resolve();
        Assert.Equal(ResolvedMasteryState.DirectMastered, onlyFramework["framework"].State);
        Assert.Equal(ResolvedMasteryState.Unknown, onlyFramework["a"].State);
        Assert.Throws<MasteryRuleException>(() =>
            new MasteryResolver(catalog, rules: [Edge("framework", "a", SameSyntax)]).Validate());
    }

    [Fact]
    public void ValidatesTrackDagAndImplicitCyclesAfterSyncGroupsAreFolded()
    {
        var catalog = Catalog();
        Assert.Throws<MasteryRuleException>(() =>
            new MasteryResolver(catalog, rules: [Edge("a", "b"), Edge("b", "a")]).Validate());
        new MasteryResolver(catalog, rules: [Edge("a", "b"), Edge("b", "a", enabled: false)]).Validate();

        InheritanceRule[] edges = [Edge("a", "b"), Edge("c", "d")];
        ConceptSyncGroup[] groups = [new(Concept, ["a", "d"]), new(Concept, ["b", "c"])];
        Assert.Throws<MasteryRuleException>(() => new MasteryResolver(catalog, rules: edges, syncGroups: groups, syncEnabled: true).Validate());
        new MasteryResolver(catalog, rules: edges, syncGroups: groups).Validate();
        Assert.Throws<MasteryRuleException>(() => new MasteryResolver(catalog, rules: [Edge("a", "b"), Edge("b", "c")],
            syncGroups: [new(Concept, ["a", "c"])], syncEnabled: true).Validate());
        new MasteryResolver(catalog with { Concepts = [new(Concept, "函数"), new(SameSyntax, "同形")] },
            rules: [Edge("a", "b", SameSyntax)], syncGroups: [new(Concept, ["a", "b"])], syncEnabled: true).Validate();
    }

    [Fact]
    public void ClickingTheSelectedStateWalksBackAndWritesOverrideOnlyWhenNeeded()
    {
        Assert.Equal(MasteryState.Familiar, MasteryRecord.AfterClick(MasteryState.DirectMastered, MasteryState.DirectMastered));
        Assert.Equal(MasteryState.Understood, MasteryRecord.AfterClick(MasteryState.Familiar, MasteryState.Familiar));
        Assert.Equal(MasteryState.OverrideUnmastered, MasteryRecord.AfterClick(MasteryState.Understood, MasteryState.Understood, true));
        Assert.Null(MasteryRecord.AfterClick(MasteryState.Understood, MasteryState.Understood));
        Assert.Equal(MasteryState.DirectMastered, MasteryRecord.AfterClick(MasteryState.DirectMastered, MasteryState.Understood));
    }

    private static Curriculum Catalog(string concept = Concept)
    {
        string[] tracks = ["a", "b", "c", "d", "e", "framework"];
        return new Curriculum
        {
            Tracks = tracks.Select(id => new Track(id, id) { Kind = id == "framework" ? TrackKind.Framework : TrackKind.Language }).ToArray(),
            Topics = [.. tracks.Select(id => new Topic(id, id, id) { ConceptId = concept }), new("c.unique", "c", "独有语法")],
            Concepts = [new(concept, "概念")]
        };
    }

    private static InheritanceRule Edge(string source, string target, string concept = Concept, bool enabled = true) =>
        new(source, target) { AllowedConceptIds = [concept], IsEnabled = enabled };
}
