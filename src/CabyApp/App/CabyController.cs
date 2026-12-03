using System.Collections.Concurrent;
using System.ComponentModel;
using System.Text.Json;
using Avalonia;
using Avalonia.Styling;
using Avalonia.Threading;
using CabyApp.Platform;
using CabyCore.Domain;
using CabyCore.Models;
using CabyCore.Network;
using CabyCore.Persistence;
using Microsoft.Data.Sqlite;

namespace CabyApp;

public sealed class CabyController(
    IPlatformServices platform, Func<CancellationToken, Task<RectD?>> selectRegion, bool previewDemo = false) : IDisposable
{
    private readonly Dictionary<TeachingPartition, TeachingResult> partitions = [];
    private readonly Dictionary<string, Lesson> expandedLessons = new(StringComparer.Ordinal);
    private readonly Dictionary<string, Topic> collectedCandidates = new(StringComparer.Ordinal);
    private readonly List<(string? TopicId, TeachingFollowUp.Turn Turn)> followUpTurns = [];
    private CancellationTokenSource? operation;
    private TeachingRequestKind? activeRequest;
    private TeachingPartition[] partialPartitions = [];
    private TeachingResult partial = new();
    private PromptContext? availableContext;
    private string? contextSummary;
    private string? activeQuestion;
    private Guid historyId;
    private bool loadMissingAfterRequest;
    private bool settingsWritable;
    private bool disposed;

    public event Action? Changed;
    public event Action? ShowPanelRequested;
    public event Action? HidePanelRequested;
    public event Action? OpenSettingsRequested;
    public event Action? OpenKnowledgeLibraryRequested;
    public event Action? OpenHistoryRequested;
    public event Action? OpenOnboardingRequested;
    public event Action<PointD, SourceSnapshot>? SelectionBubbleRequested;

    public IPlatformServices Platform { get; } = platform;
    public DataStore? Store { get; private set; }
    public SecretStore? Secrets { get; private set; }
    public LlmClient Client { get; } = new();
    public KnowledgeData Knowledge { get; private set; } = new() { Catalog = Curriculum.LoadBundled() };
    public DeviceSettings Settings { get; private set; } = new();
    public ApiProfile[] Profiles { get; private set; } = [];
    public ApiProfile? ActiveProfile => Profiles.FirstOrDefault(profile => profile.Id == Settings.ActiveProfileId);
    public TeachingPanelLayout PanelLayout { get; } = new();
    public TeachingNavigation Navigation { get; private set; } = new();
    public ExplanationSession? Session { get; private set; }
    public TeachingResult Result { get; private set; } = new();
    public AnnotationOutput? Annotation { get; private set; }
    public TeachingMode Mode { get; private set; } = TeachingMode.LogicAndSyntax;
    public RectD? Anchor { get; private set; }
    public bool IsInput { get; private set; } = true;
    public bool IsOcrPreview { get; private set; }
    public string InputText { get; private set; } = "";
    public bool CanOpenOcrSettings { get; private set; }
    public string? StartupMessage { get; private set; }
    public string? Message { get; private set; }
    public bool IsBusy => operation is not null;
    public bool CanContinue => Session is not null && PartitionsFor(Mode).Any(partition => !partitions.ContainsKey(partition));
    public bool HasContext => availableContext is not null || Session?.Source.Kind is CaptureSourceKind.Uia or CaptureSourceKind.Clipboard;
    public bool ContextEnabled => Session?.Context is not null;
    public string? ContextSource => contextSummary;
    public string? ContextPreview => Session?.Context?.Text;
    public bool FollowUpOpen { get; private set; }
    public string? FollowUpTopicId { get; private set; }
    public IReadOnlyList<TeachingFollowUp.Turn> FollowUpTurns => followUpTurns.Select(item => item.Turn).ToArray();
    public TeachingFollowUp.Turn? PendingFollowUp { get; private set; }
    public IReadOnlyDictionary<string, ResolvedMastery> Mastery { get; private set; } =
        new Dictionary<string, ResolvedMastery>(StringComparer.Ordinal);
    public IReadOnlyDictionary<string, Topic> CollectedCandidates => collectedCandidates;
    public bool IsPreview { get; } = previewDemo;

    public void Initialize()
    {
        List<string> errors = [];
        if (!IsPreview)
        {
            TryLoad(() => Store = new DataStore(), "无法打开本地数据");
            if (Store is { } store)
            {
                TryLoad(() => Knowledge = store.LoadKnowledge(), "无法加载知识库");
                TryLoad(() => Profiles = store.LoadProfiles(), "无法加载服务配置");
                TryLoad(() =>
                {
                    Settings = store.LoadDeviceSettings();
                    settingsWritable = true;
                }, "无法加载本机设置");
            }
            TryLoad(() => Secrets = new SecretStore(), "无法打开本机凭据");
            Platform.HotKeyPressed += OnHotKeyPressed;
            Platform.SelectionBubbleRequested += OnSelectionBubbleRequested;
            if (Platform.Capabilities.GlobalHotKeys)
            {
                RegisterHotKey(HotKeyAction.ExplainSelection, "selection", HotKeySpec.DefaultExplainSelection);
                RegisterHotKey(HotKeyAction.ManualInput, "manual", HotKeySpec.DefaultManualInput);
                RegisterHotKey(HotKeyAction.ScreenshotOcr, "ocr", HotKeySpec.DefaultScreenshotOcr);
            }
            if (Platform.Capabilities.SelectionBubble && Platform.SetSelectionBubbleEnabled(Settings.ShowsSelectionIcon) is { } error)
                errors.Add(error);
        }

        Mastery = Knowledge.CreateResolver().Resolve();
        ApplyTheme();
        StartupMessage = errors.Count == 0 ? null : string.Join("\n", errors);

        void TryLoad(Action load, string description)
        {
            try { load(); }
            catch (Exception error) when (IsStorageError(error))
            {
                errors.Add($"{description}。{error.Message}");
            }
        }

        void RegisterHotKey(HotKeyAction action, string setting, HotKeySpec fallback)
        {
            var key = fallback;
            if (Settings.Shortcuts.TryGetValue(setting, out var text) && !HotKeySpec.TryParse(text, out key))
                errors.Add($"无法识别快捷键「{text}」，请在设置中重新录制。");
            if (Platform.SetHotKey(action, key) is { } error)
                errors.Add(key.IsEmpty ? error : $"{key}  {error}");
        }
    }

    public void ShowRecent()
    {
        if (Session is null && InputText.Length == 0 && !IsOcrPreview)
            ShowManualInput();
        else
            ShowPanelRequested?.Invoke();
    }

    public void ShowManualInput() => ShowInput("", false, StartupMessage);

    private const string DemoSource = """
        import torch

        def normalize(batch):
            values = torch.as_tensor(batch, dtype=torch.float32)
            return values / values.norm(dim=-1, keepdim=True)
        """;

    public void ShowPreviewDemo()
    {
        if (!IsPreview)
            return;

        Knowledge = Knowledge with { Mastery = [new("python.import", MasteryState.DirectMastered)] };
        Mastery = Knowledge.CreateResolver().Resolve();
        SetupSession(new SourceSnapshot(DemoSource, CaptureSourceKind.Uia) { WindowTitle = "normalize.py" },
            summary: "预览示例 normalize.py", languageHint: "Python");
        availableContext = new PromptContext("batch = [[3, 4], [5, 12]]\nnormalize(batch)", "normalize.py");
        LoadDemoResult();
        ShowPanelRequested?.Invoke();
        Notify();
    }

    private void LoadDemoResult()
    {
        partitions[TeachingPartition.Overview] = new TeachingResult
        {
            Overview = "先把输入转换为浮点张量，再沿最后一维计算长度。每行向量除以自己的长度，得到方向相同的单位向量。",
            Status = TeachingStatus.Structured,
            CompletedSections = [TeachingSection.Overview]
        };
        partitions[TeachingPartition.Syntax] = new TeachingResult
        {
            Lessons =
            [
                DemoLesson("pytorch.tensor", "把输入转换为张量", "torch.as_tensor(batch, dtype=torch.float32)",
                    "此处用 `as_tensor` 将输入转换为浮点张量。若已有兼容张量，PyTorch 可以复用其存储。\n\n**最小示例**\n```python\nx = torch.as_tensor([3, 4])\n```"),
                DemoLesson("python.keyword-arguments", "关键字参数", "dtype=torch.float32",
                    "使用 `参数名=值` 指明要设置的参数。这里用 `dtype` 指定浮点类型。", TeachingDepth.Brief),
                DemoLesson("pytorch.broadcast", "沿最后一维广播", "values / values.norm(dim=-1, keepdim=True)",
                    "`keepdim=True` 保留长度为 1 的维度，使每行向量除以该行的范数。")
            ],
            Topics = new TopicMatches
            {
                MatchedIds = ["pytorch.tensor", "python.keyword-arguments", "pytorch.broadcast", "python.function", "python.import"],
                Discovered = [new DiscoveredTopic { CandidateId = "preview.norm", Track = "pytorch", Name = "向量范数与维度保留" }]
            },
            Status = TeachingStatus.Structured,
            CompletedSections = [TeachingSection.Syntax, TeachingSection.Topics]
        };
        RefreshResult();
    }

    private static Lesson DemoLesson(string id, string title, string quote, string body, TeachingDepth depth = TeachingDepth.Full)
    {
        var reference = new SourceReference(quote);
        return new Lesson
        {
            TopicId = id, Title = title, Body = body, Depth = depth,
            SourceRefs = [reference],
            Spans = SourceSpan.Resolve(reference, DemoSource) is { } span ? [span] : []
        };
    }

    public async Task ExplainSelectionAsync(SourceSnapshot? snapshot = null)
    {
        CancelOperation();
        using var capture = BeginOperation();
        try
        {
            var selection = snapshot is not null && !Settings.ReadsContext
                ? new SelectionCaptureResult(snapshot)
                : await Platform.CaptureSelectionAsync(Settings.ReadsContext, capture.Token);
            if (!Owns(capture))
                return;

            var source = snapshot ?? selection.Snapshot;
            var sameSelection = source is not null && selection.Snapshot is { } current && SameSelection(source, current);
            EndOperation(capture);
            if (source is null || string.IsNullOrWhiteSpace(source.Text))
            {
                ShowInput("", false, selection.Error ?? "没有读到选中的文本，请粘贴代码后开始教学。");
                return;
            }
            if (source.Text.Length > PromptBuilder.MaximumSourceLength)
            {
                ShowInput("", false, SourceTooLong());
                return;
            }

            await StartTeachingAsync(source, sameSelection ? selection.Context : null,
                sameSelection ? selection.ContextSummary : null,
                Settings.ReadsContext && (!sameSelection || selection.Context is null)
                    ? "未取得来源上下文，本次仅发送选区。" : null);
        }
        catch (OperationCanceledException) when (capture.IsCancellationRequested) { }
        finally
        {
            EndOperation(capture);
        }
    }

    public async Task ExplainManualAsync(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
            return;
        InputText = text;
        if (text.Length > PromptBuilder.MaximumSourceLength)
        {
            Message = SourceTooLong();
            Notify();
            return;
        }
        await StartTeachingAsync(new SourceSnapshot(text, IsOcrPreview ? CaptureSourceKind.Ocr : CaptureSourceKind.Manual));
    }

    public async Task StartScreenshotOcrAsync()
    {
        if (!Platform.Capabilities.ScreenshotOcr)
        {
            ShowInput("", false, "截图识别仅支持 Windows，请改用手动输入。");
            return;
        }

        CancelOperation();
        using var capture = BeginOperation();
        HidePanelRequested?.Invoke();
        RectD? region = null;
        try
        {
            region = await selectRegion(capture.Token);
            if (region is not { } rectangle || !Owns(capture))
                return;

            OcrCaptureResult recognition;
            using (var bitmap = Platform.CaptureScreenRegion(rectangle))
                recognition = await Platform.RecognizeTextAsync(bitmap, capture.Token);
            if (!Owns(capture))
                return;

            string? message = recognition.Error ?? recognition.Warning;
            if (string.IsNullOrWhiteSpace(recognition.Text))
                message ??= "没有识别到文本。可以编辑下方内容，或重新截图。";
            EndOperation(capture);
            ShowInput(recognition.Text ?? "", true, message, recognition.Error is not null, rectangle);
        }
        catch (OperationCanceledException) when (capture.IsCancellationRequested) { }
        catch (Exception error) when (error is ArgumentException or InvalidOperationException or Win32Exception or OverflowException)
        {
            if (Owns(capture))
            {
                EndOperation(capture);
                ShowInput("", true, $"截图失败。{error.Message}", anchor: region);
            }
        }
        finally
        {
            EndOperation(capture);
        }
    }

    public void OpenOcrSettings()
    {
        if (!Platform.OpenWindowsOcrSettings())
        {
            Message = "无法打开 Windows 语言设置。请手动打开「设置 → 时间和语言 → 语言和区域」。";
            Notify();
        }
    }

    public void OpenHistory(TeachingHistoryEntry entry)
    {
        SetupSession(new SourceSnapshot(entry.Source, CaptureSourceKind.Manual), languageHint: entry.Language);
        historyId = entry.Id;
        foreach (var partition in PartitionsFor(TeachingMode.LogicAndSyntax))
            if (entry.Result.Partition(partition) is { } completed)
                partitions[partition] = completed;

        Mode = (partitions.ContainsKey(TeachingPartition.Overview), partitions.ContainsKey(TeachingPartition.Syntax)) switch
        {
            (true, false) => TeachingMode.LogicOnly,
            (false, true) => TeachingMode.SyntaxOnly,
            _ => Settings.DefaultMode
        };
        if (partitions.Count == 0)
        {
            partial = entry.Result;
            partialPartitions = PartitionsFor(Mode);
        }
        RefreshResult();
        ShowPanelRequested?.Invoke();
        Notify();
    }

    public async Task SetModeAsync(TeachingMode mode)
    {
        if (Session is null || Mode == mode)
            return;
        Mode = mode;
        PanelLayout.ResetHeightPolicy();
        RefreshResult();
        Notify();
        if (IsBusy)
        {
            loadMissingAfterRequest = true;
            return;
        }
        await ContinueAsync();
    }

    public Task ContinueAsync()
    {
        var missing = PartitionsFor(Mode).Where(partition => !partitions.ContainsKey(partition)).ToArray();
        return missing.Length == 0 ? Task.CompletedTask : RunRequestAsync(new TeachingRequestKind.Teaching(missing));
    }

    public Task RegenerateAsync() => IsPreview ? Task.CompletedTask
        : RunRequestAsync(new TeachingRequestKind.Teaching(PartitionsFor(Mode), BypassCache: true));

    public void SetLessonLayout(LessonLayout layout)
    {
        if (Settings.LessonLayout != layout)
        {
            PanelLayout.ResetHeightPolicy();
            ChangeSettings(Settings with { LessonLayout = layout });
        }
    }

    public void SetSidebar(bool enabled)
    {
        if (Settings.ShowsTopicsInSidebar != enabled)
            ChangeSettings(Settings with { ShowsTopicsInSidebar = enabled });
    }

    public void SetSidebarWidth(double width)
    {
        width = Math.Clamp(width, TeachingPanelLayout.MinimumSidebarWidth, TeachingPanelLayout.MaximumSidebarWidth);
        if (Math.Abs(Settings.SidebarWidth - width) >= 1)
            ChangeSettings(Settings with { SidebarWidth = width });
    }

    public void SetPinned(bool pinned)
    {
        if (Settings.PanelPinned != pinned)
            ChangeSettings(Settings with { PanelPinned = pinned });
    }

    public void SaveWindowBounds(RectD bounds)
    {
        if (Settings.WindowBounds != bounds)
            ChangeSettings(Settings with { WindowBounds = bounds }, notify: false);
    }

    public void SetTheme(Theme theme)
    {
        if (Settings.Theme != theme)
        {
            ChangeSettings(Settings with { Theme = theme }, notify: false);
            ApplyTheme();
            Notify();
        }
    }

    public async Task ToggleContextAsync()
    {
        if (Session is not { } session || !HasContext)
            return;
        bool enable = !ContextEnabled;
        var mode = Mode;
        if (enable && availableContext is null)
        {
            CancelOperation();
            using var capture = BeginOperation();
            Notify();
            try
            {
                var selection = await Platform.CaptureSelectionAsync(true, capture.Token);
                if (!Owns(capture))
                    return;

                if (selection.Snapshot is { } current && SameSelection(session.Source, current) && selection.Context is { } context)
                {
                    availableContext = context;
                    contextSummary = selection.ContextSummary;
                }
                else
                {
                    Message = "无法读取原选区的上下文。请回到来源窗口，重新选中代码后再试。";
                    EndOperation(capture);
                    RefreshResult();
                    Notify();
                    return;
                }
            }
            catch (OperationCanceledException) when (capture.IsCancellationRequested) { return; }
            finally
            {
                EndOperation(capture);
            }
        }

        var contextForSession = enable ? availableContext : null;
        var previousContext = availableContext;
        var previousSummary = contextSummary;
        SetupSession(session.Source, contextForSession, previousSummary, session.Detected.LanguageLabel);
        availableContext = previousContext;
        Mode = mode;
        if (IsPreview)
        {
            LoadDemoResult();
            Notify();
        }
        else
        {
            Notify();
            await ContinueAsync();
        }
    }

    public void ClickMastery(string topicId, MasteryState clicked)
    {
        if (!Mastery.TryGetValue(topicId, out var resolved) ||
            clicked is not (MasteryState.Understood or MasteryState.Familiar or MasteryState.DirectMastered))
            return;

        var current = resolved.SelectedFamiliarity(Knowledge.InheritancePolicy);
        var resolver = Knowledge.CreateResolver();
        var next = MasteryRecord.AfterClick(clicked, current,
            clicked == MasteryState.Understood && current == clicked && resolver.HasAutomaticMastery(topicId));
        var records = Knowledge.Mastery.Where(record => record.TopicId != topicId).ToList();
        if (next is { } state)
            records.Add(new MasteryRecord(topicId, state));
        if (Persist(() => Store?.SetMastery([topicId], next), "无法保存熟悉度"))
        {
            Knowledge = Knowledge with { Mastery = records.ToArray() };
            Mastery = Knowledge.CreateResolver().Resolve();
        }
        Notify();
    }

    public Task ExpandAsync(string topicId)
    {
        if (Session is null || expandedLessons.ContainsKey(topicId) || Result.Lessons.Any(lesson => lesson.TopicId == topicId))
            return Task.CompletedTask;
        if (!IsPreview)
            return RunRequestAsync(new TeachingRequestKind.Expand(topicId));

        if (Session.Source.Text == DemoSource)
        {
            expandedLessons[topicId] = DemoLesson(topicId,
                Knowledge.Catalog.Topics.First(topic => topic.Id == topicId).Name,
                topicId == "python.import" ? "import torch" : "def normalize(batch):",
                "这段写法出现在当前代码中，展开后可以单独查看它的位置。");
            RefreshResult();
            Notify();
        }
        return Task.CompletedTask;
    }

    public void CollectCandidate(DiscoveredTopic candidate)
    {
        if (collectedCandidates.ContainsKey(candidate.CandidateId))
            return;
        try
        {
            var (catalog, topic) = Knowledge.Catalog.CollectDiscoveredTopic(candidate);
            var updated = Knowledge with { Catalog = catalog };
            if (ReferenceEquals(catalog, Knowledge.Catalog) || Persist(() => Store?.SaveKnowledge(updated), "无法收录知识点"))
            {
                Knowledge = updated;
                Mastery = Knowledge.CreateResolver().Resolve();
                collectedCandidates[candidate.CandidateId] = topic;
            }
        }
        catch (ArgumentException error)
        {
            Message = error.Message;
        }
        Notify();
    }

    public void SetFollowUpOpen(bool open, string? topicId = null)
    {
        FollowUpOpen = open;
        if (open)
            FollowUpTopicId = topicId;
        Notify();
    }

    public Task AskFollowUpAsync(string question)
    {
        if (Session is null || IsBusy || string.IsNullOrWhiteSpace(question))
            return Task.CompletedTask;
        if (question.Length > PromptBuilder.MaximumFollowUpLength)
        {
            Message = $"追问最多输入 {PromptBuilder.MaximumFollowUpLength} 个字符。";
            Notify();
            return Task.CompletedTask;
        }
        var topicId = FollowUpTopicId;
        if (IsPreview)
        {
            followUpTurns.Add((topicId, new(question, "这是内嵌示例回答。可以从「定位代码」回到相关语句，再对照当前代码与最小示例。")));
            Notify();
            return Task.CompletedTask;
        }
        string? explanation = topicId is null ? Result.Overview
            : Result.Lessons.FirstOrDefault(lesson => lesson.TopicId == topicId)?.Body;
        var request = new TeachingFollowUp(question)
        {
            TopicId = topicId,
            RelatedExplanation = explanation,
            RecentTurns = followUpTurns.Where(item => item.TopicId == topicId).Select(item => item.Turn).TakeLast(2).ToArray()
        };
        return RunRequestAsync(new TeachingRequestKind.FollowUp(request));
    }

    public void ClearFollowUp()
    {
        if (activeRequest is TeachingRequestKind.FollowUp)
            CancelOperation();
        followUpTurns.Clear();
        PendingFollowUp = null;
        Notify();
    }

    public void CancelRequest()
    {
        if (!IsBusy)
            return;
        CancelOperation();
        Message = "已取消生成。";
        RefreshResult();
        Notify();
    }

    public void ClosePanel()
    {
        CancelOperation();
        RefreshResult();
        HidePanelRequested?.Invoke();
        Notify();
    }

    public void RequestSettings() => OpenSettingsRequested?.Invoke();
    public void RequestKnowledgeLibrary() => OpenKnowledgeLibraryRequested?.Invoke();
    public void RequestHistory() => OpenHistoryRequested?.Invoke();
    public void RequestOnboarding() => OpenOnboardingRequested?.Invoke();

    private async Task StartTeachingAsync(SourceSnapshot source, PromptContext? context = null,
        string? summary = null, string? message = null)
    {
        SetupSession(source, context, summary);
        Message = message;
        ShowPanelRequested?.Invoke();
        Notify();
        if (IsPreview)
        {
            Message = "预览模式使用内嵌示例，当前输入未发送。";
            Notify();
        }
        else
            await ContinueAsync();
    }

    private void SetupSession(SourceSnapshot source, PromptContext? context = null, string? summary = null, string? languageHint = null)
    {
        ResetSession();
        string? extension = source.DocumentPath is { } path ? Path.GetExtension(path) : null;
        var detected = SnippetDetector.Detect(source.Text, extension, languageHint, Knowledge.Catalog);
        Session = new ExplanationSession(source, detected, Knowledge, context);
        historyId = Session.SessionId;
        availableContext = context;
        contextSummary = summary;
        Mode = Settings.DefaultMode;
        Anchor = source.SelectionBounds;
        IsInput = false;
        IsOcrPreview = false;
        CanOpenOcrSettings = false;
    }

    private void ShowInput(string text, bool ocr, string? message, bool ocrSettings = false, RectD? anchor = null)
    {
        ResetSession();
        IsInput = true;
        IsOcrPreview = ocr;
        InputText = text;
        CanOpenOcrSettings = ocrSettings;
        Anchor = anchor;
        Message = message;
        ShowPanelRequested?.Invoke();
        Notify();
    }

    private void ResetSession()
    {
        CancelOperation();
        Session?.Cancel();
        Session = null;
        partitions.Clear();
        partial = new();
        partialPartitions = [];
        expandedLessons.Clear();
        collectedCandidates.Clear();
        followUpTurns.Clear();
        FollowUpOpen = false;
        FollowUpTopicId = null;
        availableContext = null;
        contextSummary = null;
        Message = null;
        Annotation = null;
        Result = new();
        Navigation = new();
        PanelLayout.ResetHeightPolicy();
    }

    private async Task RunRequestAsync(TeachingRequestKind request)
    {
        if (Session is not { } session || IsBusy || IsPreview)
            return;
        if (ActiveProfile is not { } profile)
        {
            Message = "请在「设置 → 服务」选择活动服务后重试。";
            Notify();
            return;
        }

        string? key = null;
        if (profile.RequiresKey && !Persist(() => key = Secrets?.GetKey(profile.Id), "无法读取当前服务的 API Key"))
        {
            Notify();
            return;
        }

        using var requestOperation = BeginOperation();
        activeRequest = request;
        if (request is TeachingRequestKind.Teaching(var requested, _))
        {
            partial = new();
            partialPartitions = requested;
        }
        if (request is TeachingRequestKind.FollowUp(var followUp))
        {
            activeQuestion = followUp.Question;
            PendingFollowUp = new(followUp.Question, "");
        }

        // Only the dispatcher updates view state. A batch keeps frequent text deltas from rebuilding the panel.
        var updates = new ConcurrentQueue<TeachingRequestUpdate>();
        var scheduled = 0;
        RefreshResult();
        Notify();
        try
        {
            var outcome = await Task.Run(() => session.FulfillAsync(request, Client, profile, key, Store,
                QueueUpdate, Settings.CacheEnabled, requestOperation.Token), requestOperation.Token);
            if (!Owns(requestOperation))
                return;

            DrainUpdates();
            if (request is TeachingRequestKind.Teaching(var requestedPartitions, _))
            {
                partial = outcome.Result;
                foreach (var partition in requestedPartitions)
                    if (outcome.Result.Partition(partition) is { } completed)
                        partitions[partition] = completed;

                if (outcome.Result.Status == TeachingStatus.Structured)
                    SaveHistory(session);
            }
            else if (request is TeachingRequestKind.Expand(var topicId))
            {
                if (outcome.Result.Status == TeachingStatus.Structured &&
                    outcome.Result.Lessons.FirstOrDefault(lesson => lesson.TopicId == topicId) is { } lesson)
                    expandedLessons[topicId] = lesson;
                else if (outcome.Error is null)
                    Message = "服务未返回该知识点的结构化讲解，可以重试。";
            }
            else if (request is TeachingRequestKind.FollowUp(var question))
            {
                string? answer = outcome.Result.FollowUp;
                if (string.IsNullOrWhiteSpace(answer))
                    answer = outcome.Result.MarkdownFallback;
                if (!string.IsNullOrWhiteSpace(answer))
                    followUpTurns.Add((question.TopicId, new(question.Question, answer)));
            }

            if (outcome.Error is { } error)
                Message = error.Message;
            else if (outcome.Result.Status is TeachingStatus.Invalid or TeachingStatus.Partial)
                Message = "教学内容未完整生成，可以重试。";
            else if (outcome.Result.Status == TeachingStatus.Unstructured && request is TeachingRequestKind.Teaching)
                Message = "服务返回了普通 Markdown，结构化教学内容未生成。";
        }
        catch (OperationCanceledException) when (requestOperation.IsCancellationRequested) { }
        catch (Exception error) when (error is ArgumentException or LlmClientException)
        {
            if (Owns(requestOperation))
                Message = error.Message;
        }
        finally
        {
            if (Owns(requestOperation))
            {
                EndOperation(requestOperation);
                activeRequest = null;
                activeQuestion = null;
                PendingFollowUp = null;
                RefreshResult();
                Notify();
            }
        }

        if (Session == session && !IsBusy && !requestOperation.IsCancellationRequested && loadMissingAfterRequest)
        {
            loadMissingAfterRequest = false;
            var attempted = (request as TeachingRequestKind.Teaching)?.Partitions ?? [];
            if (PartitionsFor(Mode).Any(partition => !partitions.ContainsKey(partition) && !attempted.Contains(partition)))
                await ContinueAsync();
        }

        void QueueUpdate(TeachingRequestUpdate update)
        {
            updates.Enqueue(update);
            if (Interlocked.Exchange(ref scheduled, 1) == 0)
                Dispatcher.UIThread.Post(() => DispatcherTimer.RunOnce(DrainUpdates, TimeSpan.FromMilliseconds(36)),
                    DispatcherPriority.Background);
        }

        void DrainUpdates()
        {
            Interlocked.Exchange(ref scheduled, 0);
            if (!Owns(requestOperation) || updates.IsEmpty)
                return;

            while (updates.TryDequeue(out var update))
                switch (update)
                {
                    case TeachingRequestUpdate.Cached(var partition, var result) when request is TeachingRequestKind.Teaching:
                        partitions[partition] = result;
                        break;
                    case TeachingRequestUpdate.Preview(var streamEvent) when request is TeachingRequestKind.Teaching:
                        partial = partial.Apply(streamEvent);
                        break;
                    case TeachingRequestUpdate.Preview(TeachingStreamEvent.TextDelta(TeachingSection.FollowUp, _, var delta))
                        when activeQuestion is { } question:
                        PendingFollowUp = new(question, (PendingFollowUp?.Answer ?? "") + delta);
                        break;
                    case TeachingRequestUpdate.CacheMessage(var message):
                        Message = message;
                        break;
                }

            RefreshResult();
            Notify();
        }
    }

    private void RefreshResult()
    {
        if (Session is not { } session)
            return;
        var visible = PartitionsFor(Mode);
        var regenerating = (activeRequest as TeachingRequestKind.Teaching) is { BypassCache: true } current
            ? current.Partitions : [];
        TeachingResult? Get(TeachingPartition partition) => !visible.Contains(partition) ? null
            : !regenerating.Contains(partition) && partitions.TryGetValue(partition, out var completed) ? completed
            : partialPartitions.Contains(partition) ? partial : null;
        var overview = Get(TeachingPartition.Overview);
        var syntax = Get(TeachingPartition.Syntax);
        var lessons = syntax?.Lessons ?? [];
        if (syntax is not null && expandedLessons.Count > 0)
            lessons = [.. lessons, .. expandedLessons.Values.Where(lesson => lessons.All(existing => existing.TopicId != lesson.TopicId))];
        bool structured = visible.All(partition => partitions.ContainsKey(partition) && !regenerating.Contains(partition));
        string? fallback = !structured && visible.Any(partialPartitions.Contains) ? partial.MarkdownFallback : null;
        var next = new TeachingResult
        {
            Overview = overview?.Overview ?? "",
            Lessons = lessons,
            Topics = syntax?.Topics,
            Warnings = string.Join("\n", new[] { overview?.Warnings, syntax?.Warnings }
                .Where(warning => !string.IsNullOrWhiteSpace(warning)).Distinct(StringComparer.Ordinal)),
            MarkdownFallback = fallback,
            Status = structured ? TeachingStatus.Structured : fallback is not null && partial.Status == TeachingStatus.Unstructured
                ? TeachingStatus.Unstructured : TeachingStatus.Partial,
            CompletedSections = Mode.Sections().Where(section => section == TeachingSection.Overview
                ? overview?.CompletedSections.Contains(section) == true : syntax?.CompletedSections.Contains(section) == true).ToArray()
        };
        if (!structured)
            Annotation = null;
        else if (Annotation is null || Result.Overview != next.Overview || !Result.Lessons.SequenceEqual(next.Lessons)
            || !Result.CompletedSections.SequenceEqual(next.CompletedSections))
            Annotation = AnnotationComposer.Compose(session.Source.Text, session.Detected.Language, Mode, next);
        Result = next;
    }

    private void SaveHistory(ExplanationSession session)
    {
        if (!Settings.HistoryEnabled || Store is null)
            return;

        var saved = partitions.Values.Aggregate(new TeachingResult { Status = TeachingStatus.Invalid },
            (result, partition) => result.Merge(partition));
        Persist(() => Store.SaveHistory(new TeachingHistoryEntry
        {
            Id = historyId, Source = session.Source.Text, Language = session.Detected.LanguageLabel, Result = saved
        }, Settings.HistoryLimit), "教学已生成，但无法保存历史");
    }

    private void OnHotKeyPressed(HotKeyAction action) => Dispatcher.UIThread.Post(async () =>
    {
        if (disposed)
            return;
        switch (action)
        {
            case HotKeyAction.ExplainSelection: await ExplainSelectionAsync(); break;
            case HotKeyAction.ManualInput: ShowManualInput(); break;
            case HotKeyAction.ScreenshotOcr: await StartScreenshotOcrAsync(); break;
        }
    });

    private void OnSelectionBubbleRequested(PointD point, SourceSnapshot snapshot) => Dispatcher.UIThread.Post(() =>
    {
        if (!disposed && Settings.ShowsSelectionIcon)
            SelectionBubbleRequested?.Invoke(point, snapshot);
    });

    private CancellationTokenSource BeginOperation() => operation = new();
    private bool Owns(CancellationTokenSource candidate) => operation == candidate && !candidate.IsCancellationRequested;
    private void EndOperation(CancellationTokenSource candidate)
    {
        if (operation == candidate)
            operation = null;
    }

    private void CancelOperation()
    {
        var previous = operation;
        operation = null;
        activeRequest = null;
        activeQuestion = null;
        PendingFollowUp = null;
        loadMissingAfterRequest = false;
        previous?.Cancel();
    }

    private void ChangeSettings(DeviceSettings settings, bool notify = true)
    {
        Settings = settings;
        if (settingsWritable && !Persist(() => Store?.SaveDeviceSettings(settings), "无法保存本机设置"))
            Notify();
        else if (notify)
            Notify();
    }

    private void ApplyTheme()
    {
        if (Application.Current is { } app)
            app.RequestedThemeVariant = Settings.Theme switch
            {
                Theme.Light => ThemeVariant.Light,
                Theme.Dark => ThemeVariant.Dark,
                _ => ThemeVariant.Default
            };
    }

    private bool Persist(Action write, string description)
    {
        try
        {
            write();
            return true;
        }
        catch (Exception error) when (IsStorageError(error))
        {
            Message = $"{description}。{error.Message}";
            return false;
        }
    }

    private static bool IsStorageError(Exception error) =>
        error is DataStoreException or SqliteException or JsonException or IOException or UnauthorizedAccessException;

    private void Notify() => Changed?.Invoke();

    private static TeachingPartition[] PartitionsFor(TeachingMode mode) => mode switch
    {
        TeachingMode.LogicOnly => [TeachingPartition.Overview],
        TeachingMode.SyntaxOnly => [TeachingPartition.Syntax],
        _ => [TeachingPartition.Overview, TeachingPartition.Syntax]
    };

    private static bool SameSelection(SourceSnapshot source, SourceSnapshot current) =>
        current.Text == source.Text && current.ProcessId == source.ProcessId && current.WindowTitle == source.WindowTitle;

    private static string SourceTooLong() =>
        $"本次最多解释 {PromptBuilder.MaximumSourceLength:N0} 个字符。请缩小选区后重试。";

    public void Dispose()
    {
        if (disposed)
            return;
        disposed = true;
        CancelOperation();
        Session?.Cancel();
        Platform.HotKeyPressed -= OnHotKeyPressed;
        Platform.SelectionBubbleRequested -= OnSelectionBubbleRequested;
        Client.Dispose();
        Platform.Dispose();
    }
}
