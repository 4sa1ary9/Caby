using System.Diagnostics;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Markup.Xaml.MarkupExtensions;
using Avalonia.Media;
using CabyCore.Domain;
using CabyCore.Models;
using Track = CabyCore.Domain.Track;

namespace CabyApp.Views;

public sealed partial class OnboardingWindow : Window
{
    private static readonly string[] Roles =
    [
        "大模型算法 / AI 研究", "Agent / AI 应用开发", "后端开发", "前端开发",
        "系统 / 嵌入式 / 底层开发", "编程初学者 / 学生"
    ];

    private readonly CabyController controller = null!;
    private readonly KnowledgeData initial = null!;
    private readonly HashSet<string> selectedTracks = null!;
    private readonly HashSet<string> mastered = null!;
    private readonly Dictionary<(string Source, string Target), bool> ruleChanges = [];
    private readonly Dictionary<string, Topic> topicsById = null!;
    private readonly Dictionary<string, string> trackNames = null!;
    private string? selectedRole;
    private string customRole = "";
    private string tagsText = "";
    private string? checklistTrackId;
    private int step;
    private bool customRoleSelected;
    private bool completed;

    public event Action? OpenServiceSettingsRequested;

    public OnboardingWindow() => InitializeComponent();

    public OnboardingWindow(CabyController controller) : this()
    {
        this.controller = controller;
        initial = controller.Knowledge;
        selectedRole = initial.Learner.Role;
        customRoleSelected = selectedRole is not null && !Roles.Contains(selectedRole);
        customRole = customRoleSelected ? selectedRole! : "";
        tagsText = string.Join("，", initial.Learner.Tags);
        selectedTracks = initial.Learner.PrimaryTrackIds.Concat(initial.Learner.EnabledFrameworkIds).ToHashSet(StringComparer.Ordinal);
        mastered = initial.Mastery.Where(record => record.State == MasteryState.DirectMastered)
            .Select(record => record.TopicId).ToHashSet(StringComparer.Ordinal);
        topicsById = initial.Catalog.Topics.ToDictionary(topic => topic.Id, StringComparer.Ordinal);
        trackNames = initial.Catalog.Tracks.ToDictionary(track => track.Id, track => track.Name, StringComparer.Ordinal);

        BackButton.Click += (_, _) => ShowStep(step - 1);
        SkipButton.Click += (_, _) =>
        {
            if (completed)
                Close();
            else
                Complete(skip: true);
        };
        NextButton.Click += (_, _) =>
        {
            if (completed)
            {
                Close();
                OpenServiceSettingsRequested?.Invoke();
            }
            else if (step == 2)
                Complete(skip: false);
            else
                ShowStep(step + 1);
        };
        ShowStep(0);
    }

    private void ShowStep(int index)
    {
        Debug.Assert(index is >= 0 and <= 2);
        step = index;
        StepText.Text = $"第 {step + 1} 步，共 3 步";
        BackButton.IsEnabled = step > 0;
        NextButton.Content = step == 2 ? "完成" : "下一步";
        SetStatus(null);

        switch (step)
        {
            case 0:
                HeadingText.Text = "你的开发者身份";
                DescriptionText.Text = "身份和标签会随教学请求发送给当前服务，帮助它选择适合你的讲解方式。";
                StepBody.Content = Scroll(BuildPersona());
                break;
            case 1:
                HeadingText.Text = "常用语言与框架";
                DescriptionText.Text = "可以多选。选中的清单会用于下一步勾选，也会作为后续教学的背景。";
                StepBody.Content = Scroll(BuildTracks());
                break;
            default:
                HeadingText.Text = "勾选已掌握的知识点";
                DescriptionText.Text = "勾选项会记为已掌握。未勾选的已读懂和已熟悉记录会保留。";
                StepBody.Content = BuildChecklist();
                break;
        }

    }

    private Control BuildPersona()
    {
        var roles = new WrapPanel { ItemSpacing = 8, LineSpacing = 2 };
        var custom = new TextBox { Text = customRole, Watermark = "输入自定义身份", IsEnabled = customRoleSelected, MaxLength = 120 };
        AutomationProperties.SetName(custom, "自定义身份");
        custom.TextChanged += (_, _) => customRole = custom.Text ?? "";
        foreach (var role in Roles)
            AddRole(role, role);
        AddRole("自定义身份", null, isCustom: true);
        AddRole("暂不设置", null);

        var tags = new TextBox { Text = tagsText, Watermark = "例如 PyTorch、RAG，用逗号或顿号分隔", MaxLength = 500 };
        AutomationProperties.SetName(tags, "补充标签");
        tags.TextChanged += (_, _) => tagsText = tags.Text ?? "";
        return new StackPanel
        {
            Spacing = 10,
            Children =
            {
                Card(new StackPanel { Spacing = 6, Children = { Text("主身份", "section"), roles, custom } }),
                Card(new StackPanel { Spacing = 6, Children = { Text("补充标签（选填）", "section"), tags } })
            }
        };

        void AddRole(string label, string? value, bool isCustom = false)
        {
            var radio = new RadioButton
            {
                GroupName = "learner-role", Content = label,
                IsChecked = isCustom ? customRoleSelected : !customRoleSelected && selectedRole == value
            };
            radio.IsCheckedChanged += (_, _) =>
            {
                if (radio.IsChecked != true)
                    return;
                selectedRole = value;
                customRoleSelected = isCustom;
                custom.IsEnabled = isCustom;
            };
            roles.Children.Add(radio);
        }
    }

    private Control BuildTracks()
    {
        var rules = new StackPanel { Spacing = 6 };
        var result = new StackPanel { Spacing = 10 };
        var suggestions = Card(rules);
        result.Children.Add(TrackGroup("编程语言与工具", track => track.Kind != TrackKind.Framework));
        result.Children.Add(TrackGroup("AI 框架", track => track.Kind == TrackKind.Framework));
        result.Children.Add(suggestions);
        RefreshRules();
        return result;

        Border TrackGroup(string heading, Func<Track, bool> predicate)
        {
            var choices = new WrapPanel { ItemSpacing = 8, LineSpacing = 2 };
            foreach (var track in initial.Catalog.Tracks.Where(predicate))
            {
                var check = new CheckBox
                {
                    Content = Text(track.Name), IsChecked = selectedTracks.Contains(track.Id), MaxWidth = 260
                };
                AutomationProperties.SetName(check, track.Name);
                check.IsCheckedChanged += (_, _) =>
                {
                    if (check.IsChecked == true)
                        selectedTracks.Add(track.Id);
                    else
                        selectedTracks.Remove(track.Id);
                    SetStatus(null);
                    RefreshRules();
                };
                choices.Children.Add(check);
            }

            return Card(new StackPanel { Spacing = 3, Children = { Text(heading, "section"), choices } });
        }

        void RefreshRules()
        {
            rules.Children.Clear();
            var suggestionsForSelection = initial.Catalog.InheritanceRules
                .Where(rule => selectedTracks.Contains(rule.SourceTrackId)).ToArray();
            suggestions.IsVisible = suggestionsForSelection.Length > 0;
            if (!suggestions.IsVisible)
                return;

            rules.Children.Add(Text("单向继承建议", "section"));
            rules.Children.Add(Text("启用后，源清单中已掌握且在白名单中的概念可推导到目标清单，并沿启用的规则继续传递。目标清单的手动标记优先。", "muted"));
            foreach (var rule in suggestionsForSelection)
            {
                var key = (rule.SourceTrackId, rule.TargetTrackId);
                var concepts = string.Join("、", initial.Catalog.Concepts.Where(concept => rule.AllowedConceptIds.Contains(concept.Id))
                    .Select(concept => concept.Name));
                var check = new CheckBox
                {
                    Content = Text($"{trackNames[rule.SourceTrackId]} → {trackNames[rule.TargetTrackId]}"),
                    IsChecked = ruleChanges.GetValueOrDefault(key, rule.IsEnabled)
                };
                bool resetting = false;
                check.IsCheckedChanged += (_, _) =>
                {
                    if (resetting)
                        return;
                    bool enabled = check.IsChecked == true;
                    bool existing = ruleChanges.TryGetValue(key, out bool previous);
                    if (enabled == rule.IsEnabled)
                        ruleChanges.Remove(key);
                    else
                        ruleChanges[key] = enabled;
                    try
                    {
                        WithDraftRules(initial).CreateResolver().Validate();
                        SetStatus(null);
                    }
                    catch (MasteryRuleException error)
                    {
                        if (existing)
                            ruleChanges[key] = previous;
                        else
                            ruleChanges.Remove(key);
                        resetting = true;
                        check.IsChecked = existing ? previous : rule.IsEnabled;
                        resetting = false;
                        SetStatus(error.Message);
                    }
                };
                var scope = Text(concepts.Length > 0 ? $"影响概念 · {concepts}" : "当前白名单为空", "muted");
                scope.Margin = new Thickness(29, 0, 0, 0);
                rules.Children.Add(new StackPanel { Spacing = 1, Children = { check, scope } });
            }
        }
    }

    private Control BuildChecklist()
    {
        var tracks = initial.Catalog.Tracks.Where(track => selectedTracks.Contains(track.Id)).ToArray();
        if (tracks.Length == 0)
            return Card(Text("上一步未选择清单。你可以返回选择，或直接完成。", "muted"));

        var picker = new ComboBox
        {
            ItemsSource = tracks.Select(track => track.Name).ToArray(),
            SelectedIndex = Math.Max(0, Array.FindIndex(tracks, track => track.Id == checklistTrackId)),
            HorizontalAlignment = HorizontalAlignment.Stretch
        };
        AutomationProperties.SetName(picker, "选择语法清单");
        var list = new StackPanel { Spacing = 5 };
        var affected = new StackPanel { Spacing = 6 };
        var headers = new WrapPanel { ItemSpacing = 5, LineSpacing = 4 };
        var options = new List<(Topic Topic, CheckBox Check, TextBlock Hint)>();
        bool batching = false;

        AddPreset("全部未勾选（初学）", _ => false);
        AddPreset("已掌握基础语法", topic => topic.IsBasic);
        AddPreset("该语言已熟练（全部勾选）", _ => true);
        var columns = new Grid { ColumnDefinitions = new ColumnDefinitions("*,0.86*"), ColumnSpacing = 10 };
        var checklistScroll = Scroll(list);
        var effectCard = Card(Scroll(affected));
        Grid.SetColumn(effectCard, 1);
        columns.Children.Add(Card(checklistScroll));
        columns.Children.Add(effectCard);

        picker.SelectionChanged += (_, _) => RefreshChecklist();
        RefreshChecklist();
        Grid.SetRow(columns, 1);
        var tools = new StackPanel { Spacing = 6, Children = { picker, headers } };
        return new Grid { RowDefinitions = new RowDefinitions("Auto,*"), RowSpacing = 8, Children = { tools, columns } };

        void AddPreset(string title, Func<Topic, bool> select)
        {
            var button = new Button { Content = title, Classes = { "capsule" } };
            button.Click += (_, _) =>
            {
                batching = true;
                foreach (var (topic, check, _) in options)
                    check.IsChecked = select(topic);
                batching = false;
                Debug.Assert(options.All(item => (item.Check.IsChecked == true) == mastered.Contains(item.Topic.Id)));
                RefreshInference();
            };
            headers.Children.Add(button);
        }

        void RefreshChecklist()
        {
            if (picker.SelectedIndex < 0)
                return;

            checklistTrackId = tracks[picker.SelectedIndex].Id;
            checklistScroll.Offset = default;
            list.Children.Clear();
            options.Clear();
            var children = initial.Catalog.TopicsForBatch(checklistTrackId).ToLookup(topic => topic.ParentId);
            AddTopics(null, 0);
            if (options.Count == 0)
                list.Children.Add(Text("这份清单没有知识点。", "muted"));
            RefreshInference();

            void AddTopics(string? parentId, int depth)
            {
                foreach (var topic in children[parentId])
                {
                    var check = new CheckBox { Content = Text(topic.Name), IsChecked = mastered.Contains(topic.Id) };
                    AutomationProperties.SetName(check, topic.Name);
                    var hint = Text("", "muted");
                    hint.Margin = new Thickness(30, 0, 0, 0);
                    check.IsCheckedChanged += (_, _) =>
                    {
                        if (check.IsChecked == true)
                            mastered.Add(topic.Id);
                        else
                            mastered.Remove(topic.Id);
                        if (!batching)
                            RefreshInference();
                    };
                    var row = new StackPanel
                    {
                        Margin = new Thickness(Math.Min(depth, 3) * 12, 0, 0, 0), Children = { check, hint }
                    };
                    options.Add((topic, check, hint));
                    list.Children.Add(row);
                    AddTopics(topic.Id, depth + 1);
                }
            }
        }

        void RefreshInference()
        {
            var draft = WithDraftRules(initial.ApplyOnboardingChoices(Choices(), CheckedTopics(), initial));
            var states = draft.CreateResolver().Resolve();
            foreach (var (topic, _, hint) in options)
            {
                var resolved = states[topic.Id];
                hint.Text = resolved.State switch
                {
                    ResolvedMasteryState.Understood => "已读懂",
                    ResolvedMasteryState.Familiar => "已熟悉",
                    ResolvedMasteryState.OverrideUnmastered => "已设为未掌握",
                    ResolvedMasteryState.Synchronized or ResolvedMasteryState.Inherited =>
                        string.Join(" · ", resolved.Sources.Select(Origin).Distinct(StringComparer.Ordinal)),
                    _ => null
                };
                hint.IsVisible = hint.Text is not null;
            }

            affected.Children.Clear();
            affected.Children.Add(Text("跨语言推导预览", "section"));
            var targets = draft.Catalog.Topics
                .Select(topic => (Topic: topic, State: states[topic.Id]))
                .Where(item => item.State.State is ResolvedMasteryState.Synchronized or ResolvedMasteryState.Inherited)
                .Select(item => (item.Topic, Sources: item.State.Sources.Where(source =>
                    topicsById[source.TopicIds[0]].TrackId == checklistTrackId).ToArray()))
                .Where(item => item.Sources.Length > 0)
                .GroupBy(item => item.Topic.TrackId);
            foreach (var group in targets)
            {
                var groupContent = new StackPanel { Spacing = 4 };
                groupContent.Children.Add(Text(trackNames[group.Key], "section"));
                foreach (var (topic, sources) in group)
                {
                    var name = Text(topic.Name);
                    name.Bind(TextBlock.ForegroundProperty, new DynamicResourceExtension("Accent"));
                    ToolTip.SetTip(name, string.Join("\n", sources.Select(Origin).Distinct(StringComparer.Ordinal)));
                    groupContent.Children.Add(name);
                }
                var highlight = new Border { Padding = new Thickness(8), CornerRadius = new CornerRadius(7), Child = groupContent };
                highlight.Bind(Border.BackgroundProperty, new DynamicResourceExtension("AccentSurface"));
                affected.Children.Add(highlight);
            }
            if (affected.Children.Count == 1)
                affected.Children.Add(Text("当前清单暂无自动推导到其他清单的知识点。", "muted"));
        }

        string Origin(ResolvedMastery.Source source)
        {
            var topic = topicsById[source.TopicIds[0]];
            string kind = source.Kind == MasterySourceKind.Synchronized ? "同步自" : "继承自";
            return $"{kind} {trackNames[topic.TrackId]} · {topic.Name}";
        }
    }

    private InheritanceRule[] DraftRules() => initial.Catalog.InheritanceRules.Select(rule =>
        selectedTracks.Contains(rule.SourceTrackId) &&
        ruleChanges.TryGetValue((rule.SourceTrackId, rule.TargetTrackId), out bool enabled) && rule.IsEnabled != enabled
            ? rule with { IsEnabled = enabled } : rule).ToArray();

    private KnowledgeData WithDraftRules(KnowledgeData data) =>
        data with { Catalog = data.Catalog with { InheritanceRules = DraftRules() } };

    private LearnerProfile Choices() => new()
    {
        Role = customRoleSelected ? (string.IsNullOrWhiteSpace(customRole) ? null : customRole.Trim()) : selectedRole,
        Tags = tagsText == string.Join("，", initial.Learner.Tags) ? initial.Learner.Tags :
            tagsText.Split([',', '，', '、'], StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries)
                .Distinct(StringComparer.Ordinal).ToArray(),
        PrimaryTrackIds = initial.Catalog.Tracks.Where(track => track.Kind != TrackKind.Framework && selectedTracks.Contains(track.Id))
            .Select(track => track.Id).ToArray(),
        EnabledFrameworkIds = initial.Catalog.Tracks.Where(track => track.Kind == TrackKind.Framework && selectedTracks.Contains(track.Id))
            .Select(track => track.Id).ToArray()
    };

    private IEnumerable<string> CheckedTopics() => mastered.Where(id => selectedTracks.Contains(topicsById[id].TrackId))
        .Concat(initial.Mastery.Where(record => record.State == MasteryState.DirectMastered &&
            !selectedTracks.Contains(topicsById[record.TopicId].TrackId)).Select(record => record.TopicId));

    private void Complete(bool skip)
    {
        var choices = skip ? initial.Learner : Choices();
        var checkedTopics = skip
            ? initial.Mastery.Where(record => record.State == MasteryState.DirectMastered).Select(record => record.TopicId)
            : CheckedTopics();
        var changedRules = ruleChanges.Where(item => !skip && selectedTracks.Contains(item.Key.Source)).ToDictionary();
        if (!controller.CompleteOnboarding(choices, checkedTopics, initial, changedRules))
        {
            SetStatus(controller.Message);
            return;
        }

        if (controller.IsActiveProfileConfigured())
        {
            Close();
            return;
        }
        completed = true;
        StepText.IsVisible = false;
        HeadingText.Text = "开始使用 Caby";
        DescriptionText.Text = "配置活动服务后，即可用划词、手动输入或截图启动教学。";
        StepBody.Content = null;
        SetStatus(null);
        BackButton.IsVisible = false;
        NextButton.Content = "打开设置 → 服务";
        SkipButton.Content = "稍后配置";
    }

    private void SetStatus(string? message)
    {
        StatusText.Text = message;
        StatusText.IsVisible = !string.IsNullOrWhiteSpace(message);
    }

    private static TextBlock Text(string text, params string[] classes)
    {
        var label = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap };
        label.Classes.AddRange(classes);
        return label;
    }

    private static Border Card(Control child) => new() { Classes = { "card" }, Padding = new Thickness(10), Child = child };

    private static ScrollViewer Scroll(Control child) => new()
    {
        Content = child, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
    };
}
