using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Markup.Xaml.MarkupExtensions;
using Avalonia.Media;
using CabyCore.Domain;
using CabyCore.Models;
using CabyCore.Persistence;
using Microsoft.Data.Sqlite;
using Track = CabyCore.Domain.Track;

namespace CabyApp.Views;

public sealed partial class KnowledgeLibraryWindow : Window
{
    private readonly CabyController controller = null!;
    private string? selectedTrackId;
    private Track[]? displayedTracks;
    private string? displayedTrackId;

    public KnowledgeLibraryWindow() => InitializeComponent();

    public KnowledgeLibraryWindow(CabyController controller) : this()
    {
        this.controller = controller;
        MasteryFilter.ItemsSource = new[] { "全部", "未学", "已读懂", "已熟悉", "已掌握", "自动推导" };
        MasteryFilter.SelectedIndex = 0;
        SearchBox.TextChanged += (_, _) => RefreshChecklist();
        MasteryFilter.SelectionChanged += (_, _) => RefreshChecklist();
        ReviewExpander.Expanded += (_, _) => RefreshReview(SelectedTrack());
        ReviewExpander.Collapsed += (_, _) => ReviewExpander.Content = null;
        ChecklistTab.Click += (_, _) => ShowRules(false);
        RulesTab.Click += (_, _) => ShowRules(true);
        ProfileButton.Click += (_, _) => controller.RequestOnboarding();
        AddTrackButton.Click += async (_, _) => await EditTrackAsync();
        DeleteTrackButton.Click += async (_, _) => await DeleteTrackAsync();
        AddTopicButton.Click += async (_, _) => await AddTopicAsync();
        selectedTrackId = controller.Knowledge.Learner.PrimaryTrackIds.FirstOrDefault();
        controller.KnowledgeChanged += Refresh;
        Closed += (_, _) => controller.KnowledgeChanged -= Refresh;
        Refresh();
    }

    private Track? SelectedTrack() => controller.Knowledge.Catalog.Tracks.FirstOrDefault(track => track.Id == selectedTrackId);

    private void Refresh()
    {
        var tracks = controller.Knowledge.Catalog.Tracks;
        var selected = SelectedTrack() ?? tracks.FirstOrDefault();
        selectedTrackId = selected?.Id;
        DeleteTrackButton.IsVisible = selected?.Origin == CurriculumOrigin.Custom;
        AddTopicButton.IsEnabled = selected is not null;
        if (displayedTracks != tracks || displayedTrackId != selectedTrackId)
        {
            displayedTracks = tracks;
            displayedTrackId = selectedTrackId;
            TrackList.Children.Clear();
            AddTracks("语言与工具", tracks.Where(track => track.Kind != TrackKind.Framework));
            AddTracks("AI 框架", tracks.Where(track => track.Kind == TrackKind.Framework));
        }

        if (RulesPage.IsVisible)
            RefreshRules();
        else
        {
            RefreshChecklist();
            RefreshReview(selected);
        }

        void AddTracks(string title, IEnumerable<Track> group)
        {
            if (!group.Any())
                return;
            var caption = Label(title, "muted");
            caption.Margin = new Thickness(8, 8, 0, 3);
            TrackList.Children.Add(caption);
            foreach (var track in group)
            {
                var button = Button(track.Name, () =>
                {
                    selectedTrackId = track.Id;
                    ChecklistScroll.ScrollToHome();
                    ShowRules(false);
                });
                button.Content = new TextBlock { Text = track.Name, TextTrimming = TextTrimming.CharacterEllipsis };
                button.HorizontalAlignment = HorizontalAlignment.Stretch;
                button.HorizontalContentAlignment = HorizontalAlignment.Left;
                button.Classes.Set("selected", selectedTrackId == track.Id);
                AutomationProperties.SetName(button, track.Name);
                ToolTip.SetTip(button, track.Name);
                TrackList.Children.Add(button);
            }
        }
    }

    private void ShowRules(bool rules)
    {
        ChecklistPage.IsVisible = !rules;
        RulesPage.IsVisible = rules;
        ChecklistTab.Classes.Set("selected", !rules);
        RulesTab.Classes.Set("selected", rules);
        SetStatus(null);
        Refresh();
    }

    private void RefreshChecklist()
    {
        if (!ChecklistPage.IsVisible)
            return;
        TopicList.Children.Clear();
        var catalog = controller.Knowledge.Catalog;
        var topics = catalog.Topics.Where(topic => topic.TrackId == selectedTrackId).ToArray();
        if (topics.Length == 0)
        {
            TopicList.Children.Add(Label(selectedTrackId is null ? "新建清单后即可添加知识点。" : "清单为空。可新建知识点。", "muted"));
            return;
        }

        var query = SearchBox.Text?.Trim() ?? "";
        var children = topics.ToLookup(topic => topic.ParentId, StringComparer.Ordinal);
        var byId = catalog.Topics.ToDictionary(topic => topic.Id, StringComparer.Ordinal);
        var trackNames = catalog.Tracks.ToDictionary(track => track.Id, track => track.Name, StringComparer.Ordinal);
        var explicitIds = controller.Knowledge.Mastery.Select(record => record.TopicId).ToHashSet(StringComparer.Ordinal);
        var pending = new Stack<(Topic Topic, int Depth)>(children[null].Reverse().Select(topic => (topic, 0)));
        while (pending.TryPop(out var item))
        {
            var (topic, depth) = item;
            foreach (var child in children[topic.Id].Reverse())
                pending.Push((child, depth + 1));

            var resolved = controller.Mastery[topic.Id];
            bool automatic = resolved.State is ResolvedMasteryState.Inherited or ResolvedMasteryState.Synchronized;
            var familiarity = resolved.Familiarity(controller.Knowledge.InheritancePolicy);
            bool matchesFilter = MasteryFilter.SelectedIndex switch
            {
                1 => familiarity == TeachingFamiliarity.Unlearned,
                2 => familiarity == TeachingFamiliarity.Understood,
                3 => familiarity == TeachingFamiliarity.Familiar,
                4 => familiarity == TeachingFamiliarity.Mastered,
                5 => automatic,
                _ => true
            };
            if (!matchesFilter || (!topic.Name.Contains(query, StringComparison.OrdinalIgnoreCase) &&
                !topic.Aliases.Any(alias => alias.Contains(query, StringComparison.OrdinalIgnoreCase))))
                continue;

            var row = new StackPanel { Spacing = 4 };
            row.Children.Add(Label(topic.Name + (topic.Dialect is { } dialect ? $"（{dialect}）" : ""), "section"));
            row.Children.Add(Label(StatusFor(resolved, familiarity), "muted"));
            var actions = Actions();
            AddMasteryAction(MasteryState.Understood, "已读懂", "understood");
            AddMasteryAction(MasteryState.Familiar, "已熟悉", "familiar");
            AddMasteryAction(MasteryState.DirectMastered, "已掌握", "mastered");
            if (explicitIds.Contains(topic.Id))
                actions.Children.Add(Button("恢复自动推导", () => Perform(() => controller.SetMastery([topic.Id], null), "已清除显式熟悉度。")));
            if (children.Contains(topic.Id))
                actions.Children.Add(AsyncButton("批量…", () => BatchAsync(topic)));
            row.Children.Add(actions);

            var card = Card(row);
            card.Margin = new Thickness(Math.Min(depth, 4) * 12, 0, 0, 0);
            TopicList.Children.Add(card);

            void AddMasteryAction(MasteryState state, string label, string style)
            {
                var button = Button(label, () => Perform(() => controller.ChangeMastery(topic.Id, state)), style);
                bool selected = resolved.SelectedFamiliarity(controller.Knowledge.InheritancePolicy) == state;
                button.Classes.Set("selected", selected);
                ToolTip.SetTip(button, selected ? "再次点击回退一档。" : $"设为{label}。");
                AutomationProperties.SetName(button, $"{topic.Name}，{label}");
                actions.Children.Add(button);
            }
        }

        if (TopicList.Children.Count == 0)
            TopicList.Children.Add(Label("没有符合条件的知识点。", "muted"));

        string StatusFor(ResolvedMastery mastery, TeachingFamiliarity familiarity)
        {
            string label = familiarity switch
            {
                TeachingFamiliarity.Understood => "已读懂",
                TeachingFamiliarity.Familiar => "已熟悉",
                TeachingFamiliarity.Mastered => "已掌握",
                _ when mastery.State == ResolvedMasteryState.OverrideUnmastered => "未学（手动覆盖）",
                _ => "未学"
            };
            var sources = mastery.Sources.Where(source => source.Kind != MasterySourceKind.Direct)
                .Select(source => (source.Kind == MasterySourceKind.Synchronized ? "同步自 " : "继承自 ") +
                    string.Join(" → ", source.TopicIds.SkipLast(1).Select(id =>
                    {
                        var sourceTopic = byId[id];
                        return $"{trackNames[sourceTopic.TrackId]} · {sourceTopic.Name}";
                    }))).Distinct(StringComparer.Ordinal).ToArray();
            return sources.Length == 0 ? label : label + "\n" + string.Join("\n", sources);
        }
    }

    private void RefreshReview(Track? track)
    {
        ReviewExpander.IsVisible = track is not null;
        if (track is null || !ReviewExpander.IsExpanded)
            return;
        var knowledge = controller.Knowledge;
        var topics = knowledge.Catalog.Topics.Where(topic => topic.TrackId == track.Id).ToDictionary(topic => topic.Id);
        var review = new StackPanel { Spacing = 8 };
        review.Children.Add(Label("已掌握项", "section"));
        var mastered = topics.Values.Where(topic => controller.Mastery[topic.Id].Familiarity(knowledge.InheritancePolicy) ==
            TeachingFamiliarity.Mastered).ToArray();
        if (mastered.Length == 0)
            review.Children.Add(Label("当前清单暂无已掌握项。", "muted"));
        foreach (var topic in mastered)
        {
            var actions = Actions();
            actions.Children.Add(Button("记录复习", () => Perform(() => controller.RecordReview(topic.Id), $"已记录「{topic.Name}」的复习。")));
            actions.Children.Add(Button("恢复未掌握", () => Perform(() => controller.SetMastery([topic.Id], MasteryState.OverrideUnmastered),
                $"已将「{topic.Name}」设为未学。")));
            actions.Children.Add(Button("打开教学", () => Perform(() => OpenReview(topic))));
            review.Children.Add(new StackPanel { Spacing = 2, Children = { Label(topic.Name), actions } });
        }

        review.Children.Add(Label("最近复习记录", "section"));
        var last = knowledge.Reviews.Where(record => topics.ContainsKey(record.TopicId))
            .OrderByDescending(record => record.ReviewedAt).Take(10).ToArray();
        if (last.Length == 0)
            review.Children.Add(Label("暂无复习记录。", "muted"));
        foreach (var record in last)
            review.Children.Add(Label($"{record.ReviewedAt.ToLocalTime():yyyy-MM-dd HH:mm}  ·  {topics[record.TopicId].Name}", "muted"));
        ReviewExpander.Content = review;
    }

    private void OpenReview(Topic topic)
    {
        var lesson = controller.LoadHistory().FirstOrDefault(entry => entry.Result.Lessons.Any(item => item.TopicId == topic.Id));
        if (lesson is not null)
            controller.OpenHistory(lesson, topic.Id);
        else
            controller.ShowManualInput("");
    }

    private Task EditTrackAsync()
    {
        var name = new TextBox { Watermark = "例如 Kotlin" };
        var kind = new ComboBox { ItemsSource = new[] { "编程语言", "AI 框架" }, SelectedIndex = 0 };
        var template = new CheckBox { Content = "从通用编程模板复制知识点" };
        var fields = new StackPanel { Spacing = 8, Children = { Label("清单名称"), name, Label("清单类型"), kind, template } };
        AutomationProperties.SetName(name, "清单名称");
        AutomationProperties.SetName(kind, "清单类型");
        return ShowEditorAsync("新建清单", fields, "创建", () =>
        {
            var knowledge = controller.Knowledge;
            var track = new Track("custom." + Guid.NewGuid().ToString("N"), name.Text!.Trim())
            {
                Kind = kind.SelectedIndex == 1 ? TrackKind.Framework : TrackKind.Language
            };
            controller.SaveKnowledge(knowledge with { Catalog = knowledge.Catalog.AddCustomTrack(track, template.IsChecked == true) });
            selectedTrackId = track.Id;
            SearchBox.Clear();
            MasteryFilter.SelectedIndex = 0;
            ShowRules(false);
            SetStatus($"已创建「{track.Name}」。");
        }, () => string.IsNullOrWhiteSpace(name.Text) ? "输入清单名称。" : null, [name]);
    }

    private Task DeleteTrackAsync()
    {
        if (SelectedTrack() is not { Origin: CurriculumOrigin.Custom } track)
            return Task.CompletedTask;
        var knowledge = controller.Knowledge;
        int topics = knowledge.Catalog.Topics.Count(topic => topic.TrackId == track.Id);
        int rules = knowledge.Catalog.InheritanceRules.Count(rule => rule.SourceTrackId == track.Id || rule.TargetTrackId == track.Id);
        int groups = knowledge.SyncGroups.Count(group => group.TrackIds.Contains(track.Id));
        var fields = new StackPanel { Spacing = 8, Children =
        {
            Label($"删除「{track.Name}」及其 {topics} 个知识点、熟悉度和复习记录。"),
            Label($"将移除 {rules} 条关联继承规则，并从 {groups} 个同步组中移除该清单。", "muted")
        } };
        return ShowEditorAsync("删除自定义清单", fields, "删除清单", () =>
        {
            var current = controller.Knowledge;
            var catalog = current.Catalog;
            var removedTopics = catalog.Topics.Where(topic => topic.TrackId == track.Id).Select(topic => topic.Id).ToHashSet();
            controller.SaveKnowledge(current with
            {
                Catalog = catalog with
                {
                    Tracks = catalog.Tracks.Where(item => item.Id != track.Id).ToArray(),
                    Topics = catalog.Topics.Where(topic => !removedTopics.Contains(topic.Id)).ToArray(),
                    InheritanceRules = catalog.InheritanceRules.Where(rule => rule.SourceTrackId != track.Id && rule.TargetTrackId != track.Id).ToArray()
                },
                Learner = current.Learner with
                {
                    PrimaryTrackIds = current.Learner.PrimaryTrackIds.Where(id => id != track.Id).ToArray(),
                    EnabledFrameworkIds = current.Learner.EnabledFrameworkIds.Where(id => id != track.Id).ToArray()
                },
                Mastery = current.Mastery.Where(record => !removedTopics.Contains(record.TopicId)).ToArray(),
                Reviews = current.Reviews.Where(record => !removedTopics.Contains(record.TopicId)).ToArray(),
                SyncGroups = current.SyncGroups.Select(group => group with { TrackIds = group.TrackIds.Where(id => id != track.Id).ToArray() })
                    .Where(group => group.TrackIds.Length > 1)
                    .DistinctBy(group => (group.ConceptId, string.Join('\0', group.TrackIds.Order(StringComparer.Ordinal)))).ToArray()
            });
            SetStatus($"已删除「{track.Name}」。");
        }, danger: true);
    }

    private Task AddTopicAsync()
    {
        if (SelectedTrack() is not { } track)
            return Task.CompletedTask;
        var topics = controller.Knowledge.Catalog.Topics.Where(topic => topic.TrackId == track.Id).ToArray();
        var name = new TextBox { Watermark = "知识点名称" };
        var parent = new ComboBox { ItemsSource = new[] { "无" }.Concat(topics.Select(topic => topic.Name)).ToArray(), SelectedIndex = 0 };
        var fields = new StackPanel { Spacing = 8, Children = { Label("知识点名称"), name, Label("所属大类（可选）"), parent } };
        AutomationProperties.SetName(name, "知识点名称");
        AutomationProperties.SetName(parent, "所属大类");
        return ShowEditorAsync($"为 {track.Name} 新建知识点", fields, "创建", () =>
        {
            var knowledge = controller.Knowledge;
            if (knowledge.Catalog.FindTopic(name.Text!, track.Id) is not null)
                throw new ArgumentException("名称或别名已存在。");
            var topic = new Topic(track.Id + "." + Guid.NewGuid().ToString("N"), track.Id, name.Text!.Trim())
            {
                ParentId = parent.SelectedIndex > 0 ? topics[parent.SelectedIndex - 1].Id : null
            };
            controller.SaveKnowledge(knowledge with { Catalog = knowledge.Catalog with { Topics = [.. knowledge.Catalog.Topics, topic] } });
            SearchBox.Clear();
            MasteryFilter.SelectedIndex = 0;
            SetStatus($"已添加「{topic.Name}」。");
        }, () => string.IsNullOrWhiteSpace(name.Text) ? "输入知识点名称。" : null, [name]);
    }

    private Task BatchAsync(Topic topic)
    {
        var topics = controller.Knowledge.Catalog.DescendantsForBatch(topic.Id);
        var mode = new ComboBox { ItemsSource = new[] { "全部标记为已掌握", "全部设为未学" }, SelectedIndex = 0 };
        AutomationProperties.SetName(mode, "批量熟悉度操作");
        var fields = new StackPanel { Spacing = 8, Children =
        {
            Label($"这项操作会改写以下 {topics.Length} 个知识点的熟悉度。"), mode,
            Label(string.Join("\n", topics.Select(item => item.Name)), "muted")
        } };
        return ShowEditorAsync($"批量更新「{topic.Name}」", fields, "应用", () =>
        {
            controller.SetMastery(topics.Select(item => item.Id), mode.SelectedIndex == 0 ? MasteryState.DirectMastered : MasteryState.OverrideUnmastered);
            SetStatus($"已批量更新 {topics.Length} 个知识点。");
        });
    }

    private Task ShowEditorAsync(string title, StackPanel fields, string submitText, Action apply,
        Func<string?>? validate = null, IEnumerable<Control>? watch = null, bool danger = false)
    {
        var dialog = new Window
        {
            Title = title, Width = 460, SizeToContent = SizeToContent.Height, MaxHeight = 560,
            CanResize = false, ShowInTaskbar = false, WindowStartupLocation = WindowStartupLocation.CenterOwner, Icon = Icon
        };
        dialog.Bind(BackgroundProperty, new DynamicResourceExtension("OpaqueSurface"));
        var status = Label("", "muted");
        status.IsVisible = false;
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        var submit = Button(submitText, () =>
        {
            try
            {
                if (validate?.Invoke() is { } validation)
                {
                    SetDialogStatus(validation);
                    return;
                }
                apply();
                dialog.Close();
            }
            catch (Exception error) when (IsKnowledgeError(error))
            {
                SetDialogStatus(error.Message);
            }
        }, danger ? "danger" : "selected");
        var cancel = Button("取消", dialog.Close);
        cancel.IsCancel = true;
        var actions = Actions();
        actions.HorizontalAlignment = HorizontalAlignment.Right;
        actions.Children.AddRange([cancel, submit]);
        var fieldScroll = new ScrollViewer { Content = fields, MaxHeight = 365, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        dialog.Content = new StackPanel { Margin = new Thickness(18), Spacing = 12, Children = { fieldScroll, status, actions } };
        if (validate is not null)
        {
            foreach (var input in watch ?? [])
                input.PropertyChanged += (_, e) =>
                {
                    if (e.Property == TextBox.TextProperty || e.Property == SelectingItemsControl.SelectedIndexProperty ||
                        e.Property == ToggleButton.IsCheckedProperty)
                        RefreshValidation();
                };
            RefreshValidation();
        }
        return dialog.ShowDialog(this);

        void RefreshValidation()
        {
            var error = validate!();
            submit.IsEnabled = error is null;
            SetDialogStatus(error);
        }

        void SetDialogStatus(string? error)
        {
            status.Text = error;
            status.IsVisible = !string.IsNullOrWhiteSpace(error);
        }
    }

    private void Perform(Action action, string? success = null)
    {
        try
        {
            action();
            SetStatus(success);
        }
        catch (Exception error) when (IsKnowledgeError(error))
        {
            SetStatus(error.Message);
        }
    }

    private void SetStatus(string? status)
    {
        StatusText.Text = status;
        StatusText.IsVisible = !string.IsNullOrWhiteSpace(status);
    }

    private static bool IsKnowledgeError(Exception error) => error is DataStoreException or MasteryRuleException or SqliteException
        or IOException or UnauthorizedAccessException or ArgumentException;

    private static TextBlock Label(string text, string? style = null)
    {
        var label = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap };
        if (style is not null)
            label.Classes.Add(style);
        return label;
    }

    private static Button Button(string label, Action action, string? style = null)
    {
        var button = NewButton(label, style);
        button.Click += (_, _) => action();
        return button;
    }

    private static Button AsyncButton(string label, Func<Task> action)
    {
        var button = NewButton(label);
        button.Click += async (_, _) => await action();
        return button;
    }

    private static Button NewButton(string label, string? style = null)
    {
        var button = new Button { Content = label, Classes = { "capsule" } };
        if (style is not null)
            button.Classes.Add(style);
        return button;
    }

    private static Border Card(Control content) => new() { Classes = { "card" }, Padding = new Thickness(11, 8), Child = content };

    private static WrapPanel Actions() => new() { ItemSpacing = 4, LineSpacing = 4 };
}
