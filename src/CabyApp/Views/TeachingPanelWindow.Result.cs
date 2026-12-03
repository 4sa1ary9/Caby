using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Markup.Xaml.MarkupExtensions;
using Avalonia.Media;
using Avalonia.Threading;
using CabyApp.Styling;
using CabyCore.Domain;
using CabyCore.Models;

namespace CabyApp.Views;

public sealed partial class TeachingPanelWindow
{
    private readonly CodeBoxView sourceCode = new();
    private readonly StackPanel resultPreamble = new() { Spacing = 8 };
    private readonly Panel cardPreambleSlot = new();
    private readonly StackPanel overviewLessons = new() { Spacing = 8 };
    private readonly StackPanel cardDetails = new() { Spacing = 8 };
    private readonly Panel pageTopics = new();
    private readonly Panel cardTopics = new();
    private readonly StackPanel topicsContent = new() { Spacing = 7 };
    private readonly VerticalWaveFill cardWave = new();
    private readonly VerticalWaveFill sidebarWave = new();
    private readonly TextBlock warningText = new() { TextWrapping = TextWrapping.Wrap };
    private readonly LessonMarkdownView overviewMarkdown = new();
    private readonly LessonMarkdownView fallbackMarkdown = new();
    private readonly Dictionary<string, LessonCard> lessonCards = new(StringComparer.Ordinal);
    private readonly HashSet<string> examplePages = new(StringComparer.Ordinal);
    private readonly Dictionary<TeachingMode, Button> modeButtons = [];
    private readonly List<(TextBlock Question, LessonMarkdownView Answer)> followUpViews = [];
    private Button overviewToggle = null!, overviewCopy = null!, syntaxToggle = null!, overviewLayout = null!, cardLayout = null!;
    private Button previousCard = null!, pageNumber = null!, nextCard = null!;
    private Border warningsCard = null!, overviewCard = null!, syntaxHeader = null!, topicsCard = null!;
    private ScrollViewer overviewText = null!;
    private bool syntaxCollapsed, overviewCollapsed, skippedCollapsed = true;
    private string? displayedCard;
    private string[] displayedLessons = [];
    private (TopicMatches? Matches, IReadOnlyDictionary<string, ResolvedMastery> Mastery, int Collected, bool Busy,
        bool Collapsed, bool Sidebar, InheritancePolicy Policy) topicsState;
    private (string Id, string Title)[] topicsWithLessons = [];

    private bool ShowsSyntax => controller.Mode != TeachingMode.LogicOnly &&
        (controller.Result.Status != TeachingStatus.Unstructured || controller.Result.CompletedSections.Contains(TeachingSection.Syntax));
    private bool IsCardLayout => ShowsSyntax && !syntaxCollapsed && controller.Settings.LessonLayout == LessonLayout.Cards &&
        controller.Result.Lessons.Length > 0;

    private void BuildResultContent()
    {
        var modes = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2 };
        AddMode(TeachingMode.LogicOnly, "逻辑概览");
        AddMode(TeachingMode.LogicAndSyntax, "逻辑 + 语法");
        AddMode(TeachingMode.SyntaxOnly, "仅语法");
        sourceCode.SourcePressed += OnSourcePressed;

        warningsCard = new Border { Child = warningText, Padding = new Thickness(9, 6), CornerRadius = new CornerRadius(8) };
        warningsCard.Bind(Border.BackgroundProperty, new DynamicResourceExtension("FamiliarSurface"));
        warningText.Bind(TextBlock.ForegroundProperty, new DynamicResourceExtension("Familiar"));

        overviewToggle = ResultButton("", () =>
        {
            overviewCollapsed = !overviewCollapsed;
            RefreshOverview();
            ScheduleMeasure();
        }, "header");
        overviewCopy = ResultButton("复制", CopyOverviewAsync, "quiet");
        ToolTip.SetTip(overviewCopy, "复制整体逻辑");
        overviewText = new ScrollViewer
        {
            Content = overviewMarkdown, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Margin = new Thickness(0, 6, 0, 0)
        };
        overviewCard = ResultCard(new StackPanel { Children = { HeadingRow(overviewToggle, overviewCopy), overviewText } });
        var modeCapsule = new Border
        {
            Classes = { "card" }, Padding = new Thickness(2), CornerRadius = new CornerRadius(18),
            HorizontalAlignment = HorizontalAlignment.Center, Child = modes
        };
        resultPreamble.Children.AddRange([modeCapsule, sourceCode, warningsCard, overviewCard, fallbackMarkdown]);
        OverviewHost.Children.AddRange([resultPreamble, overviewLessons, pageTopics]);

        syntaxToggle = ResultButton("", () =>
        {
            syntaxCollapsed = !syntaxCollapsed;
            RefreshResultContent();
            ScheduleMeasure();
        }, "header");
        overviewLayout = ResultButton("通览", () => controller.SetLessonLayout(LessonLayout.Overview));
        cardLayout = ResultButton("逐卡", () => controller.SetLessonLayout(LessonLayout.Cards));
        syntaxHeader = ResultCard(HeadingRow(syntaxToggle, new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 2, Children = { overviewLayout, cardLayout }
        }));

        CardsPreamble.Content = cardPreambleSlot;
        CurrentCardBody.Children.AddRange([cardDetails, cardWave]);
        Grid.SetRow(cardWave, 1);
        SidebarBody.Children.Add(sidebarWave);
        Grid.SetRow(sidebarWave, 1);
        StretchToViewport(CurrentCardScroll, CurrentCardBody);
        StretchToViewport(SidebarScroll, SidebarBody);
        topicsCard = ResultCard(topicsContent);

        previousCard = ResultButton("上一张", () => { MoveCard(-1); });
        pageNumber = ResultButton("", () =>
        {
            var lessons = controller.Result.Lessons;
            OpenResultMenu(pageNumber, lessons.Select((lesson, index) => ResultMenuItem(
                $"{index + 1}. {LessonTitle(lesson)}", () => ShowLesson(lesson.TopicId))), PlacementMode.Bottom);
        });
        ToolTip.SetTip(pageNumber, "跳转到指定卡片");
        nextCard = ResultButton("下一张", () => { MoveCard(1); });
        CardPager.Children.AddRange([previousCard, pageNumber, nextCard]);

        ResultColumns.SizeChanged += (_, _) => UpdateSidebar();
        FollowUpEditor.MaxLength = PromptBuilder.MaximumFollowUpLength;
        AutomationProperties.SetName(Progress, "正在生成");

        void AddMode(TeachingMode mode, string label)
        {
            var button = ResultButton(label, () => controller.SetModeAsync(mode));
            modeButtons.Add(mode, button);
            modes.Children.Add(button);
        }
    }

    private void ResetResultContent()
    {
        syntaxCollapsed = overviewCollapsed = false;
        skippedCollapsed = true;
        topicsState = default;
        topicsWithLessons = [];
        topicsContent.Children.Clear();
        examplePages.Clear();
        ClearLessonHosts();
        FollowUpHistory.Children.Clear();
        followUpViews.Clear();
        FollowUpScroll.Offset = default;
        OverviewScroll.Offset = default;
        CardsPreamble.Offset = default;
        SidebarScroll.Offset = default;
        sourceCode.ResetView();
    }

    private void RefreshResultContent()
    {
        if (controller.Session is not { } session)
            return;

        var result = controller.Result;
        foreach (var (mode, button) in modeButtons)
            SetSelected(button, controller.Mode == mode);

        RefreshSourceCode();
        SetMessage(warningText, result.Warnings);
        warningsCard.IsVisible = warningText.IsVisible;
        RefreshOverview();
        fallbackMarkdown.Markdown = result.MarkdownFallback ?? "";
        fallbackMarkdown.IsVisible = !string.IsNullOrWhiteSpace(fallbackMarkdown.Markdown);

        bool cards = IsCardLayout;
        if (CardsHost.IsVisible != cards)
        {
            ClearLessonHosts();
            if (cards)
            {
                OverviewHost.Children.Remove(resultPreamble);
                cardPreambleSlot.Children.Add(resultPreamble);
            }
            else
            {
                cardPreambleSlot.Children.Remove(resultPreamble);
                OverviewHost.Children.Insert(0, resultPreamble);
            }
            OverviewScroll.IsVisible = !cards;
            CardsHost.IsVisible = cards;
        }

        var headerHost = cards ? (Panel)CardsHeader : OverviewHost;
        MoveTo(syntaxHeader, headerHost, cards ? 0 : 1);
        syntaxHeader.IsVisible = ShowsSyntax;
        SetFoldLabel(syntaxToggle, "语法教学", syntaxCollapsed);
        SetSelected(overviewLayout, controller.Settings.LessonLayout == LessonLayout.Overview);
        SetSelected(cardLayout, controller.Settings.LessonLayout == LessonLayout.Cards);

        if (cards && controller.Navigation.CardIndex(result.Lessons) is int index)
        {
            var card = GetLessonCard(result.Lessons[index], index, session, paged: true);
            if (displayedCard != card.TopicId)
            {
                CurrentCardHeader.Children.Clear();
                cardDetails.Children.Clear();
                CurrentCardHeader.Children.Add(card.Header);
                cardDetails.Children.AddRange([card.Body, cardTopics]);
                CurrentCardScroll.Offset = default;
                displayedCard = card.TopicId;
            }

            CardPager.IsVisible = result.Lessons.Length > 1;
            previousCard.IsEnabled = index > 0;
            nextCard.IsEnabled = index + 1 < result.Lessons.Length;
            pageNumber.Content = $"{index + 1} / {result.Lessons.Length}  ▾";
            AutomationProperties.SetName(pageNumber, $"第 {index + 1} 张，共 {result.Lessons.Length} 张，点击跳转");
        }
        else
        {
            overviewLessons.IsVisible = ShowsSyntax && !syntaxCollapsed && result.Lessons.Length > 0;
            var ids = result.Lessons.Select(lesson => lesson.TopicId).ToArray();
            if (!displayedLessons.SequenceEqual(ids))
            {
                overviewLessons.Children.Clear();
                displayedLessons = ids;
            }

            if (overviewLessons.IsVisible)
            {
                for (int i = 0; i < result.Lessons.Length; i++)
                {
                    var card = GetLessonCard(result.Lessons[i], i, session, paged: false);
                    if (i == overviewLessons.Children.Count)
                        overviewLessons.Children.Add(card.Container);
                }
            }
        }

        PlaceTopics();
        RefreshFollowUp();
        SetMessage(ResultMessage, controller.Message);
        FollowUpButton.Content = controller.FollowUpOpen ? "收起追问" : "继续追问";
        GenerateButton.Content = controller.CanContinue ? "继续生成" : "重新生成";
        GenerateButton.IsEnabled = !controller.IsBusy && !controller.IsPreview;
        Progress.IsVisible = CancelButton.IsVisible = controller.IsBusy;
    }

    private void ClearLessonHosts()
    {
        overviewLessons.Children.Clear();
        CurrentCardHeader.Children.Clear();
        cardDetails.Children.Clear();
        CurrentCardScroll.Offset = default;
        displayedLessons = [];
        displayedCard = null;
        lessonCards.Clear();
    }

    private void RefreshSourceCode()
    {
        if (controller.Session is not { } session)
            return;

        var annotation = controller.Annotation;
        var navigation = controller.Navigation;
        var ranges = ShowsSyntax && controller.Result.Lessons.Any(lesson => navigation.SelectedTopicIds.Contains(lesson.TopicId))
            ? navigation.HighlightedRanges(annotation) : [];
        sourceCode.SetCode(session.Source.Text, session.Detected.LanguageLabel, annotation, ranges);
    }

    private void RefreshOverview()
    {
        string markdown = controller.Result.Overview;
        overviewMarkdown.Markdown = markdown;
        overviewCard.IsVisible = controller.Mode != TeachingMode.SyntaxOnly && !string.IsNullOrWhiteSpace(markdown);
        overviewText.IsVisible = !overviewCollapsed;
        overviewText.MaxHeight = controller.Mode == TeachingMode.LogicAndSyntax ? 200 : double.PositiveInfinity;
        overviewText.VerticalScrollBarVisibility = controller.Mode == TeachingMode.LogicAndSyntax
            ? ScrollBarVisibility.Auto : ScrollBarVisibility.Disabled;
        SetFoldLabel(overviewToggle, "整体逻辑", overviewCollapsed);
    }

    private async Task CopyOverviewAsync()
    {
        if (Clipboard is not { } clipboard)
            return;
        try
        {
            await clipboard.SetTextAsync(controller.Result.Overview);
            overviewCopy.Content = "已复制";
        }
        catch (Exception error) when (error is InvalidOperationException or System.Runtime.InteropServices.ExternalException)
        {
            overviewCopy.Content = "复制失败";
        }
        DispatcherTimer.RunOnce(() => overviewCopy.Content = "复制", TimeSpan.FromSeconds(2));
    }

    private LessonCard GetLessonCard(Lesson lesson, int index, ExplanationSession session, bool paged)
    {
        if (!lessonCards.TryGetValue(lesson.TopicId, out var card))
        {
            var id = lesson.TopicId;
            var heading = Label("", "section");
            var title = ResultButton("", () =>
            {
                controller.Navigation.SetCollapsed(id, !controller.Navigation.IsCollapsed(id));
                RefreshResultContent();
                ScheduleMeasure();
            }, "header");
            title.Content = heading;
            title.HorizontalAlignment = HorizontalAlignment.Stretch;
            var badgeText = Label("速览");
            badgeText.Bind(TextBlock.ForegroundProperty, new DynamicResourceExtension("Accent"));
            var badge = new Border { Child = badgeText, Padding = new Thickness(6, 2), CornerRadius = new CornerRadius(6) };
            badge.Bind(Border.BackgroundProperty, new DynamicResourceExtension("AccentSurface"));

            var locate = ResultButton("定位代码", () =>
            {
                controller.Navigation.Locate(id, controller.Result.Lessons);
                RefreshResultContent();
                sourceCode.ScrollToHighlight();
            });
            ToolTip.SetShowOnDisabled(locate, true);
            var actions = ActionRow();
            var mastery = AddMasteryButtons(actions, id);
            actions.Children.AddRange([locate, ResultButton("追问", () => controller.SetFollowUpOpen(true, id))]);

            var header = new StackPanel
            {
                Spacing = 4,
                Children = { HeadingRow(paged ? heading : title, badge), actions }
            };
            var markdown = new LessonMarkdownView();
            var code = new StackPanel { Spacing = 5 };
            var body = new StackPanel { Spacing = 8, Children = { markdown, code } };
            var container = paged ? null : ResultCard(new StackPanel { Spacing = 8, Children = { header, body } });
            card = new LessonCard(id, header, body, heading, title, badge, locate, mastery, markdown, code, container);
            lessonCards.Add(id, card);
        }

        string titleText = $"{index + 1}. {LessonTitle(lesson)}";
        bool collapsed = !paged && controller.Navigation.IsCollapsed(lesson.TopicId);
        if (paged)
            card.Heading.Text = titleText;
        else
        {
            card.Heading.Text = $"{(collapsed ? "›" : "⌄")}  {titleText}";
            AutomationProperties.SetName(card.Toggle, $"{(collapsed ? "展开" : "折叠")}{titleText}");
        }
        card.Body.IsVisible = !collapsed;
        card.Badge.IsVisible = lesson.Depth == TeachingDepth.Brief;
        SetSelected(card.Locate, controller.Navigation.SelectedSpans.Count > 0 &&
            controller.Navigation.SelectedTopicIds.Contains(lesson.TopicId));
        UpdateMasteryButtons(card.Mastery, lesson.TopicId);

        if (card.Lesson == lesson)
            return card;

        if (card.Lesson?.Spans != lesson.Spans)
            card.Current = LessonCode.Current(session.Source.Text, lesson.Spans);
        var example = LessonCode.ExtractExample(lesson.Body);
        var language = session.Detected.LanguageLabel;
        if (card.Lesson?.Spans != lesson.Spans || card.Example?.Text != example?.Text || card.Example?.Language != example?.Language)
            BuildLessonCode(card, language, example);

        card.Example = example;
        card.Lesson = lesson;
        card.Markdown.Markdown = example?.Body ?? lesson.Body;
        card.Markdown.IsVisible = card.Markdown.Markdown.Length > 0;
        card.Locate.IsEnabled = card.Current is not null;
        ToolTip.SetTip(card.Locate, card.Current is not null ? "高亮顶部代码框中对应的全部位置" :
            lesson.SourceRefs.Length == 0 ? "这张卡片没有提供可定位的原文引用" : "引用无法在选区原文中唯一定位");
        return card;
    }

    private void BuildLessonCode(LessonCard card, string? language, LessonCode.Example? example)
    {
        var current = card.Current;
        var host = card.Code;
        host.Children.Clear();
        host.IsVisible = current is not null || example is not null;
        if (!host.IsVisible)
            return;

        var panel = new Border { Classes = { "code" }, Padding = new Thickness(9, 6) };
        var text = current is null ? null : LessonMarkdownView.CreateCode(current.Text, language, ActualThemeVariant, current.HighlightedRanges);
        var sample = example is null ? null : LessonMarkdownView.CreateCode(example.Text, example.Language ?? language, ActualThemeVariant);
        if (text is not null && sample is not null)
        {
            var currentButton = MakeButton("当前代码", []);
            var exampleButton = MakeButton("最小示例", []);
            currentButton.Click += (_, _) => Select(false);
            exampleButton.Click += (_, _) => Select(true);
            var tabs = ActionRow();
            tabs.Children.AddRange([currentButton, exampleButton]);
            host.Children.Add(tabs);
            Select(examplePages.Contains(card.TopicId));

            void Select(bool showExample)
            {
                if (showExample)
                    examplePages.Add(card.TopicId);
                else
                    examplePages.Remove(card.TopicId);
                panel.Child = showExample ? sample : text;
                SetSelected(currentButton, !showExample);
                SetSelected(exampleButton, showExample);
            }
        }
        else
        {
            host.Children.Add(Label(text is null ? "最小示例" : "当前代码", "muted"));
            panel.Child = text ?? sample;
        }
        host.Children.Add(panel);
    }

    private void RefreshCardTheme()
    {
        sidebarWave.InvalidateVisual();
        cardWave.InvalidateVisual();
    }

    private void OnSourcePressed(int offset, Control anchor)
    {
        if (!ShowsSyntax)
            return;
        var navigation = controller.Navigation;
        var lessons = controller.Result.Lessons;
        if (navigation.SelectSource(offset, controller.Annotation, lessons) is { } id)
        {
            ShowLesson(id);
            return;
        }

        RefreshSourceCode();
        if (navigation.SelectedTopicIds.Count > 1)
        {
            OpenResultMenu(anchor, navigation.SelectedTopicIds.Select(topicId => ResultMenuItem(
                LessonTitle(lessons.First(lesson => lesson.TopicId == topicId)), () =>
                {
                    navigation.Locate(topicId, lessons);
                    ShowLesson(topicId);
                })), PlacementMode.Pointer);
        }
    }

    private void ShowLesson(string topicId)
    {
        syntaxCollapsed = false;
        controller.Navigation.ShowCard(topicId);
        controller.Navigation.SetCollapsed(topicId, false);
        RefreshResultContent();
        if (!IsCardLayout && lessonCards.TryGetValue(topicId, out var card))
            Dispatcher.UIThread.Post(() => card.Header.BringIntoView(), DispatcherPriority.Loaded);
        ScheduleMeasure();
    }

    private bool MoveCard(int delta)
    {
        var navigation = controller.Navigation;
        var lessons = controller.Result.Lessons;
        int? index = navigation.CardIndex(lessons);
        if (!navigation.MoveCard(delta, lessons))
            return false;
        if (index != navigation.CardIndex(lessons))
            RefreshResultContent();
        return true;
    }

    private void OpenResultMenu(Control anchor, IEnumerable<MenuItem> items, PlacementMode placement)
    {
        activeMenu?.Close();
        var menu = new ContextMenu { ItemsSource = items.ToArray(), Placement = placement };
        menu.Closed += (_, _) =>
        {
            if (activeMenu == menu)
                activeMenu = null;
        };
        activeMenu = menu;
        menu.Open(anchor);
    }

    private static MenuItem ResultMenuItem(string label, Action chosen)
    {
        var item = new MenuItem { Header = label };
        item.Click += (_, _) => chosen();
        return item;
    }

    private sealed class LessonCard(string topicId, StackPanel header, StackPanel body, TextBlock heading, Button toggle,
        Border badge, Button locate, Button[] mastery, LessonMarkdownView markdown, StackPanel code, Border? container)
    {
        public string TopicId { get; } = topicId;
        public StackPanel Header { get; } = header;
        public StackPanel Body { get; } = body;
        public TextBlock Heading { get; } = heading;
        public Button Toggle { get; } = toggle;
        public Border Badge { get; } = badge;
        public Button Locate { get; } = locate;
        public Button[] Mastery { get; } = mastery;
        public LessonMarkdownView Markdown { get; } = markdown;
        public StackPanel Code { get; } = code;
        public Border Container => container!;
        public Lesson? Lesson { get; set; }
        public LessonCode.Snippet? Current { get; set; }
        public LessonCode.Example? Example { get; set; }
    }

    private static readonly (MasteryState State, string Label, string Style, string Effect, string Rollback)[] MasteryLevels =
    [
        (MasteryState.Understood, "已读懂", "understood", "保留完整讲解，排在未学知识点之后", "未学"),
        (MasteryState.Familiar, "已熟悉", "familiar", "后续只给简短的语法速览", "已读懂"),
        (MasteryState.DirectMastered, "已掌握", "mastered", "后续默认跳过，仍可临时展开", "已熟悉")
    ];

    private Button[] AddMasteryButtons(Panel row, string topicId)
    {
        var buttons = MasteryLevels.Select(level => ResultButton(level.Label,
            () => controller.ClickMastery(topicId, level.State), "capsule", level.Style)).ToArray();
        row.Children.AddRange(buttons);
        UpdateMasteryButtons(buttons, topicId);
        return buttons;
    }

    private void UpdateMasteryButtons(Button[] buttons, string topicId)
    {
        bool known = controller.Mastery.TryGetValue(topicId, out var resolved);
        var selected = resolved?.SelectedFamiliarity(controller.Knowledge.InheritancePolicy);

        for (int i = 0; i < buttons.Length; i++)
        {
            var level = MasteryLevels[i];
            bool active = selected == level.State;
            buttons[i].IsEnabled = known;
            SetSelected(buttons[i], active);
            ToolTip.SetShowOnDisabled(buttons[i], true);
            ToolTip.SetTip(buttons[i], !known ? "收录到知识库后可标记熟悉度" : active
                ? $"当前为{level.Label}。再次点击回退到{level.Rollback}。" +
                    (level.State == MasteryState.Understood ? "若存在同步或继承来源，会保留显式未学状态。" : "")
                : $"设为{level.Label}。{level.Effect}。");
            AutomationProperties.SetName(buttons[i], active ? $"{level.Label}，当前档位" : level.Label);
        }
    }

    private void RefreshTopics(ExplanationSession session)
    {
        var result = controller.Result;
        var lessons = result.Lessons.Select(lesson => (Id: lesson.TopicId, Title: LessonTitle(lesson))).ToArray();
        bool sidebar = SidebarScroll.IsVisible;
        var state = (result.Topics, controller.Mastery, controller.CollectedCandidates.Count, controller.IsBusy, skippedCollapsed,
            sidebar, controller.Knowledge.InheritancePolicy);
        if (topicsState == state && topicsWithLessons.SequenceEqual(lessons))
            return;

        topicsState = state;
        topicsWithLessons = lessons;
        topicsContent.Children.Clear();
        topicsContent.Children.Add(Label("本次涉及知识点", "section"));
        if (lessons.Length > 0)
        {
            topicsContent.Children.Add(Label("本次教学知识点", "muted"));
            foreach (var (topicId, title) in lessons)
            {
                var button = ResultButton("", () => ShowLesson(topicId), "header");
                var label = Label(title);
                button.Content = label;
                AutomationProperties.SetName(button, title);
                var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
                AddMasteryButtons(actions, topicId);
                if (sidebar)
                {
                    label.TextWrapping = TextWrapping.NoWrap;
                    label.TextTrimming = TextTrimming.CharacterEllipsis;
                    button.HorizontalAlignment = HorizontalAlignment.Stretch;
                    ToolTip.SetTip(button, title);
                    topicsContent.Children.Add(HeadingRow(button, actions));
                }
                else
                {
                    var row = ActionRow();
                    row.Children.AddRange([button, actions]);
                    row.SizeChanged += (_, e) =>
                    {
                        if (e.NewSize.Width > 0)
                            button.MaxWidth = e.NewSize.Width;
                    };
                    topicsContent.Children.Add(row);
                }
            }
        }

        var matches = result.Topics;
        var remaining = (matches?.MatchedIds ?? []).Except(lessons.Select(lesson => lesson.Id), StringComparer.Ordinal).ToArray();
        var skipped = remaining.Where(id => session.TeachingDepthFor(id) == TeachingDepth.Skip).ToArray();
        var unopened = remaining.Except(skipped, StringComparer.Ordinal).ToArray();
        if (unopened.Length > 0)
        {
            topicsContent.Children.Add(Label("本次未展开的知识点", "muted"));
            foreach (var id in unopened)
                AddUnopened(id, skipped: false);
        }

        if (matches?.Discovered is { Length: > 0 } candidates)
        {
            topicsContent.Children.Add(Label("新发现候选", "muted"));
            foreach (var candidate in candidates)
            {
                var row = new StackPanel { Spacing = 3 };
                row.Children.Add(Label($"{candidate.Name} · {candidate.Track}"));
                if (controller.CollectedCandidates.TryGetValue(candidate.CandidateId, out var collected))
                {
                    row.Children.Add(Label("已收录", "muted"));
                    var actions = ActionRow();
                    AddMasteryButtons(actions, collected.Id);
                    row.Children.Add(actions);
                }
                else
                    row.Children.Add(ResultButton("收录", () => controller.CollectCandidate(candidate)));
                topicsContent.Children.Add(row);
            }
        }

        if (skipped.Length > 0)
        {
            var toggle = ResultButton("", () =>
            {
                skippedCollapsed = !skippedCollapsed;
                RefreshTopics(session);
                ScheduleMeasure();
            }, "header");
            SetFoldLabel(toggle, $"已掌握 / 本次跳过（{skipped.Length}）", skippedCollapsed);
            topicsContent.Children.Add(toggle);
            if (!skippedCollapsed)
                foreach (var id in skipped)
                    AddUnopened(id, skipped: true);
        }

        if (topicsContent.Children.Count == 1 && matches is not null)
            topicsContent.Children.Add(Label("本次没有匹配到知识点。", "muted"));

        void AddUnopened(string id, bool skipped)
        {
            var row = new StackPanel { Spacing = 4 };
            var expand = ResultButton(skipped ? "临时展开" : "展开讲解", async () =>
            {
                await controller.ExpandAsync(id);
                if (controller.Session?.SessionId == session.SessionId && controller.Result.Lessons.Any(lesson => lesson.TopicId == id))
                    ShowLesson(id);
            });
            expand.IsEnabled = !controller.IsBusy;
            row.Children.Add(HeadingRow(Label(TopicName(id)), expand));
            if (skipped)
                row.Children.Add(Label(MasterySource(id), "muted"));
            var actions = ActionRow();
            AddMasteryButtons(actions, id);
            row.Children.Add(actions);
            topicsContent.Children.Add(row);
        }
    }

    private string MasterySource(string topicId)
    {
        var sources = controller.Mastery.GetValueOrDefault(topicId)?.Sources ?? [];
        var descriptions = sources.Select(source => source.Kind switch
        {
            MasterySourceKind.Direct => "直接标记为已掌握",
            MasterySourceKind.Synchronized => "同步自 " + TopicName(source.TopicIds[0], withTrack: true),
            _ => "继承自 " + string.Join(" → ", source.TopicIds.SkipLast(1).Select(id => TopicName(id, withTrack: true)))
        });
        return sources.Length == 0 ? "生成时已跳过，此知识点的熟悉度已更新。" : string.Join("\n", descriptions.Distinct());
    }

    private string LessonTitle(Lesson lesson) => string.IsNullOrWhiteSpace(lesson.Title) ? TopicName(lesson.TopicId) : lesson.Title;

    private string TopicName(string id, bool withTrack = false)
    {
        var catalog = controller.Knowledge.Catalog;
        if (catalog.Topics.FirstOrDefault(topic => topic.Id == id) is not { } item)
            return id;
        return withTrack && catalog.Tracks.FirstOrDefault(track => track.Id == item.TrackId) is { } parent
            ? $"{parent.Name} · {item.Name}" : item.Name;
    }

    private void PlaceTopics()
    {
        if (!hadView)
            return;
        bool sidebar = SidebarScroll.IsVisible;
        var target = sidebar ? (Panel)SidebarBody : IsCardLayout ? cardTopics : pageTopics;
        MoveTo(topicsCard, target);
        topicsCard.IsVisible = ShowsSyntax && (controller.Result.Topics is not null || controller.Result.Lessons.Length > 0);
        if (topicsCard.IsVisible && controller.Session is { } session)
            RefreshTopics(session);
        sidebarWave.IsVisible = topicsCard.IsVisible;
    }

    private void UpdateSidebar()
    {
        if (resizingSidebar)
            return;

        var columns = ResultColumns.ColumnDefinitions;
        double shellBorders = Shell.BorderThickness.Left + Shell.BorderThickness.Right;
        double width = ResultColumns.Bounds.Width > 0 ? ResultColumns.Bounds.Width + shellBorders : Width;
        double sidebar = controller.IsInput || !controller.Settings.ShowsTopicsInSidebar ? 0 :
            controller.PanelLayout.DisplayedSidebarWidth(controller.Settings.SidebarWidth, width);
        bool visible = sidebar > 0;
        SidebarScroll.IsVisible = SidebarSplitter.IsVisible = visible;

        columns[0].MinWidth = visible ? TeachingPanelLayout.MinimumMainWidth - shellBorders : 0;
        columns[1].Width = new GridLength(visible ? TeachingPanelLayout.SidebarHandleWidth : 0);
        columns[2].MinWidth = visible ? TeachingPanelLayout.MinimumSidebarWidth : 0;
        columns[2].MaxWidth = visible
            ? Math.Min(TeachingPanelLayout.MaximumSidebarWidth, width - TeachingPanelLayout.MinimumMainWidth - TeachingPanelLayout.SidebarHandleWidth)
            : 0;
        columns[2].Width = new GridLength(sidebar);
        PlaceTopics();
    }

    private void SaveSidebarWidth()
    {
        if (!SidebarSplitter.IsVisible || currentMonitor.Scale <= 0)
            return;

        double width = ResultColumns.ColumnDefinitions[2].ActualWidth;
        var current = controller.Settings;
        double previous = controller.PanelLayout.DisplayedSidebarWidth(current.SidebarWidth, ClientSize.Width);
        if (Math.Abs(width - previous) >= 1)
        {
            controller.PanelLayout.FinishLiveResize(Frame(currentMonitor), true, current with { SidebarWidth = width });
            controller.SetSidebarWidth(width);
            ScheduleSave();
        }
        UpdateSidebar();
    }

    private void RefreshFollowUp()
    {
        var turns = controller.FollowUpTurns;
        var pending = controller.PendingFollowUp;
        int count = turns.Count + (pending is null ? 0 : 1);
        bool wasOpen = FollowUpDrawer.IsVisible;
        bool atEnd = FollowUpScroll.Offset.Y >= FollowUpScroll.ScrollBarMaximum.Y - 8;
        FollowUpDrawer.IsVisible = controller.FollowUpOpen;
        FollowUpTitle.Text = controller.FollowUpTopicId is { } id
            ? $"追问 {TopicName(id)}" : "追问当前代码";
        FollowUpScroll.IsVisible = count > 0;
        ClearFollowUpButton.IsVisible = count > 0;
        while (followUpViews.Count > count)
        {
            followUpViews.RemoveAt(followUpViews.Count - 1);
            FollowUpHistory.Children.RemoveAt(FollowUpHistory.Children.Count - 1);
        }
        bool changed = false;
        for (int i = 0; i < count; i++)
        {
            if (i == followUpViews.Count)
            {
                var questionLabel = Label("", "section");
                var answerView = new LessonMarkdownView();
                followUpViews.Add((questionLabel, answerView));
                FollowUpHistory.Children.Add(new StackPanel { Spacing = 4, Children = { questionLabel, answerView } });
                changed = true;
            }

            var turn = i < turns.Count ? turns[i] : pending!;
            var (question, answer) = followUpViews[i];
            var response = turn.Answer.Length == 0 && i == turns.Count ? "正在生成回答…" : turn.Answer;
            changed |= question.Text != turn.Question || answer.Markdown != response;
            question.Text = turn.Question;
            answer.Markdown = response;
        }
        if (controller.FollowUpOpen && (!wasOpen || changed && atEnd))
            Dispatcher.UIThread.Post(FollowUpScroll.ScrollToEnd, DispatcherPriority.Loaded);
    }

    private void ShowContext()
    {
        if (contextFlyout?.IsOpen == true)
        {
            contextFlyout.Hide();
            return;
        }

        if (controller.Session is not { } session)
            return;

        var status = Label("", "section");
        var source = Label("", "muted");
        var preview = new SelectableTextBlock { TextWrapping = TextWrapping.Wrap };
        var message = Label("", "muted");
        LocalTextMenus.Attach(preview);
        var previewScroll = new ScrollViewer
        {
            Content = preview, MaxHeight = 210, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        var toggle = new Button { Classes = { "capsule" } };
        var content = new StackPanel
        {
            Width = 310, Spacing = 7, Children = { status, source, previewScroll, message, toggle }
        };
        toggle.Click += async (_, _) =>
        {
            toggle.IsEnabled = false;
            await controller.ToggleContextAsync();
            SetMessage(message, controller.Message);
            UpdateContent();
        };
        var flyout = new Flyout { Content = content, Placement = PlacementMode.BottomEdgeAlignedRight };
        contextFlyout = flyout;
        UpdateContent();
        flyout.ShowAt(ContextButton);

        void UpdateContent()
        {
            bool enabled = controller.ContextEnabled;
            status.Text = enabled ? "完整上下文已开启" : "完整上下文已关闭";
            var kind = session.Source.Kind switch
            {
                CaptureSourceKind.Uia => "来源窗口的 UI Automation",
                CaptureSourceKind.Clipboard => "剪贴板选区",
                CaptureSourceKind.Ocr => "截图识别",
                _ => "手动输入"
            };
            source.Text = string.Join("\n", new[] { controller.ContextSource ?? kind,
                enabled ? session.Context?.FileOrWindowName : null }.Where(text => !string.IsNullOrWhiteSpace(text)));
            preview.Text = controller.ContextPreview ?? (controller.HasContext ? "关闭时只发送选区。" : "当前来源没有可读取的额外上下文。");
            toggle.Content = enabled ? "关闭完整上下文" : "开启完整上下文";
            toggle.IsVisible = toggle.IsEnabled = controller.HasContext;
        }
    }

    private static void MoveTo(Control child, Panel target, int? index = null)
    {
        if (child.Parent == target)
            return;
        if (child.Parent is Panel previous)
            previous.Children.Remove(child);
        target.Children.Insert(index ?? target.Children.Count, child);
    }

    private static void StretchToViewport(ScrollViewer scroll, Grid grid)
    {
        scroll.PropertyChanged += (_, e) =>
        {
            if (e.Property == ScrollViewer.ViewportProperty)
                grid.MinHeight = scroll.Viewport.Height;
        };
    }

    private static Border ResultCard(Control child) => new()
    {
        Classes = { "card" }, Padding = new Thickness(10, 6), Child = child
    };

    private static WrapPanel ActionRow() => new() { ItemSpacing = 4, LineSpacing = 3 };

    private static Grid HeadingRow(Control heading, Control trailing)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto"), ColumnSpacing = 6 };
        heading.VerticalAlignment = trailing.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(trailing, 1);
        grid.Children.AddRange([heading, trailing]);
        return grid;
    }

    private static TextBlock Label(string text, params string[] classes)
    {
        var label = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap };
        label.Classes.AddRange(classes);
        return label;
    }

    private static Button ResultButton(string label, Action action, params string[] classes)
    {
        var button = MakeButton(label, classes);
        button.Click += (_, _) => action();
        return button;
    }

    private static Button ResultButton(string label, Func<Task> action, params string[] classes)
    {
        var button = MakeButton(label, classes);
        button.Click += async (_, _) => await action();
        return button;
    }

    private static Button MakeButton(string label, string[] classes)
    {
        var button = new Button { Content = label };
        button.Classes.AddRange(classes.Length > 0 ? classes : ["capsule"]);
        return button;
    }

    private static void SetFoldLabel(Button button, string title, bool collapsed)
    {
        button.Content = $"{(collapsed ? "›" : "⌄")}  {title}";
        AutomationProperties.SetName(button, $"{(collapsed ? "展开" : "折叠")}{title}");
    }
}
