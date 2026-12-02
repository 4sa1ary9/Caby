using System.Text.Json.Serialization;
using CabyCore.Domain;

namespace CabyCore.Models;

public sealed record LearnerProfile
{
    public string? Role { get; set; }
    public string[] Tags { get; set; } = [];
    [JsonPropertyName("primaryTrackIDs")] public string[] PrimaryTrackIds { get; set; } = [];
    [JsonPropertyName("enabledFrameworkIDs")] public string[] EnabledFrameworkIds { get; set; } = [];
}

public sealed record ReviewRecord
{
    public Guid Id { get; set; } = Guid.NewGuid();
    [JsonPropertyName("topicID")] public string TopicId { get; set; } = "";
    public DateTimeOffset ReviewedAt { get; set; } = DateTimeOffset.UtcNow;
}

public sealed record KnowledgeData
{
    [JsonRequired] public Curriculum Catalog { get; set; } = new();
    public LearnerProfile Learner { get; set; } = new();
    public string TeachingLanguage { get; set; } = "简体中文";
    public bool KeepsEnglishTerms { get; set; } = true;
    public InheritancePolicy InheritancePolicy { get; set; } = InheritancePolicy.BriefSyntax;
    public MasteryRecord[] Mastery { get; set; } = [];
    public ConceptSyncGroup[] SyncGroups { get; set; } = [];
    public bool SyncEnabled { get; set; }
    public ReviewRecord[] Reviews { get; set; } = [];

    public KnowledgeData ApplyOnboardingChoices(LearnerProfile choices, IEnumerable<string> mastered, KnowledgeData initial)
    {
        var before = initial.Mastery.Where(record => record.State == MasteryState.DirectMastered)
            .Select(record => record.TopicId).ToHashSet(StringComparer.Ordinal);
        var after = mastered.ToHashSet(StringComparer.Ordinal);
        var added = Catalog.Topics.Select(topic => topic.Id).Where(id => after.Contains(id) && !before.Contains(id))
            .ToHashSet(StringComparer.Ordinal);
        var retained = Mastery.Where(record => !added.Contains(record.TopicId) &&
            !(record.State == MasteryState.DirectMastered && before.Contains(record.TopicId) && !after.Contains(record.TopicId)));
        return this with
        {
            Learner = Learner with
            {
                Role = choices.Role != initial.Learner.Role ? choices.Role : Learner.Role,
                Tags = choices.Tags.SequenceEqual(initial.Learner.Tags) ? Learner.Tags : choices.Tags,
                PrimaryTrackIds = MergeTracks(choices.PrimaryTrackIds, initial.Learner.PrimaryTrackIds, Learner.PrimaryTrackIds),
                EnabledFrameworkIds = MergeTracks(choices.EnabledFrameworkIds, initial.Learner.EnabledFrameworkIds, Learner.EnabledFrameworkIds)
            },
            Mastery = [.. retained, .. added.Order(StringComparer.Ordinal).Select(id => new MasteryRecord(id, MasteryState.DirectMastered))]
        };
    }

    private string[] MergeTracks(string[] selected, string[] starting, string[] current)
    {
        var before = starting.ToHashSet(StringComparer.Ordinal);
        var after = selected.ToHashSet(StringComparer.Ordinal);
        if (before.SetEquals(after))
            return current;

        var merged = current.Except(before.Except(after)).Union(after.Except(before)).ToHashSet(StringComparer.Ordinal);
        return Catalog.Tracks.Select(track => track.Id).Where(merged.Contains).ToArray();
    }

    public MasteryResolver CreateResolver() => new(Catalog, Mastery, syncGroups: SyncGroups, syncEnabled: SyncEnabled);
}

[JsonConverter(typeof(CamelCaseEnumConverter<LessonLayout>))]
public enum LessonLayout { Overview, Cards }
[JsonConverter(typeof(CamelCaseEnumConverter<Theme>))]
public enum Theme { System, Light, Dark }

public sealed record DeviceSettings
{
    public const double DefaultSidebarWidth = 325.0;

    public bool OnboardingCompleted { get; set; }
    public TeachingMode DefaultMode { get; set; } = TeachingMode.LogicAndSyntax;
    public LessonLayout LessonLayout { get; set; } = LessonLayout.Overview;
    public bool ShowsTopicsInSidebar { get; set; }
    public double SidebarWidth { get; set; } = DefaultSidebarWidth;
    public bool PanelPinned { get; set; }
    [JsonPropertyName("activeProfileID")] public Guid? ActiveProfileId { get; set; }
    public bool ReadsContext { get; set; }
    public bool ShowsSelectionIcon { get; set; }
    public bool HistoryEnabled { get; set; } = true;
    public int HistoryLimit { get; set; } = 100;
    public bool CacheEnabled { get; set; } = true;
    public Theme Theme { get; set; } = Theme.System;
    public bool LaunchAtLogin { get; set; }
    public RectD? WindowBounds { get; set; }
    public Dictionary<string, string> Shortcuts { get; set; } = new()
    {
        ["selection"] = HotKeySpec.ExplainSelectionText,
        ["manual"] = HotKeySpec.ManualInputText,
        ["ocr"] = HotKeySpec.ScreenshotOcrText
    };
}

public class DataStoreException(string message, Exception? innerException = null) : Exception(message, innerException);
