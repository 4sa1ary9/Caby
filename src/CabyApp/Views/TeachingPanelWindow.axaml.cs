using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml.MarkupExtensions;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using Avalonia.Threading;
using CabyApp.Platform;
using CabyCore.Domain;
using CabyCore.Models;

namespace CabyApp.Views;

public sealed partial class TeachingPanelWindow : Window
{
    private readonly CabyController controller = null!;
    private readonly DispatcherTimer saveBoundsTimer = new() { Interval = TimeSpan.FromMilliseconds(240) };
    private readonly DispatcherTimer measureTimer = new() { Interval = TimeSpan.FromMilliseconds(110) };
    private bool quitting, hadView, wasInput, hadFollowUp, appliedPinned, appliedSidebar, resizingSidebar;
    private double appliedSidebarWidth;
    private string? appliedInput, appliedQuestionTopic;
    private Guid? presentedSession;
    private Flyout? contextFlyout;
    private ContextMenu? activeMenu;
    private MonitorWorkArea currentMonitor;

    public TeachingPanelWindow() => InitializeComponent();

    public TeachingPanelWindow(CabyController controller, Bitmap? logo = null, WindowIcon? icon = null) : this()
    {
        this.controller = controller;
        Icon = icon;
        BrandLogo.Source = logo;
        BrandLogo.IsVisible = logo is not null;
        SetGlyph(CloseButton, "关闭", "M 3,3 L 13,13 M 13,3 L 3,13");
        SetGlyph(SidebarButton, "知识点侧边栏", "M 1,2 L 15,2 L 15,14 L 1,14 Z M 10,2 L 10,14");
        SetPinGlyph();
        BuildResultContent();
        LocalTextMenus.Attach(SourceEditor);
        LocalTextMenus.Attach(FollowUpEditor);

        PinButton.Click += (_, _) => controller.SetPinned(!controller.Settings.PanelPinned);
        CloseButton.Click += (_, _) => controller.ClosePanel();
        SidebarButton.Click += (_, _) => controller.SetSidebar(!controller.Settings.ShowsTopicsInSidebar);
        ContextButton.Click += (_, _) => ShowContext();
        SubmitButton.Click += async (_, _) => await SubmitAsync();
        OcrSettingsButton.Click += (_, _) => controller.OpenOcrSettings();
        FollowUpButton.Click += (_, _) => controller.SetFollowUpOpen(!controller.FollowUpOpen);
        GenerateButton.Click += async (_, _) =>
        {
            if (controller.CanContinue)
                await controller.ContinueAsync();
            else
                await controller.RegenerateAsync();
        };
        CancelButton.Click += (_, _) => controller.CancelRequest();
        ClearFollowUpButton.Click += (_, _) => controller.ClearFollowUp();
        SendFollowUpButton.Click += async (_, _) => await AskAsync();
        SourceEditor.TextChanged += (_, _) => RefreshEditorActions();
        FollowUpEditor.TextChanged += (_, _) => RefreshEditorActions();
        AddHandler(KeyDownEvent, HandleKeyDown, RoutingStrategies.Tunnel);
        TitleDragArea.PointerPressed += StartMove;
        ToolbarDragArea.PointerPressed += StartMove;
        AddHandler(PointerPressedEvent, StartResize, RoutingStrategies.Tunnel);
        BodyArea.SizeChanged += (_, _) => ResizePreamble();
        OverviewHost.SizeChanged += (_, _) => ScheduleMeasure();

        SidebarSplitter.DragStarted += (_, _) => resizingSidebar = true;
        SidebarSplitter.DragCompleted += (_, _) =>
        {
            resizingSidebar = false;
            Dispatcher.UIThread.Post(SaveSidebarWidth, DispatcherPriority.Loaded);
        };
        SidebarSplitter.KeyUp += (_, e) =>
        {
            if (e.Key is Key.Left or Key.Right)
                Dispatcher.UIThread.Post(SaveSidebarWidth, DispatcherPriority.Loaded);
        };
        PositionChanged += (_, _) => ScheduleSave();
        Resized += (_, e) =>
        {
            if (!IsVisible || e.Reason != WindowResizeReason.User)
                return;
            currentMonitor = MonitorAt(WindowPoint());
            controller.PanelLayout.PreserveResultHeight();
            controller.PanelLayout.FinishLiveResize(Frame(currentMonitor), !controller.IsInput, controller.Settings);
            ScheduleSave();
        };
        PropertyChanged += (_, e) =>
        {
            if (e.Property == ActualTransparencyLevelProperty)
                UpdateBackdrop();
        };
        ActualThemeVariantChanged += (_, _) =>
        {
            ApplyWindowMode();
            RefreshCardTheme();
        };
        Deactivated += (_, _) =>
        {
            if (!OperatingSystem.IsWindows() && !controller.IsPreview)
                Dispatcher.UIThread.Post(DismissIfTransient, DispatcherPriority.Background);
        };
        Closing += (_, e) =>
        {
            if (quitting || e.CloseReason == WindowCloseReason.ApplicationShutdown)
                return;
            e.Cancel = true;
            controller.ClosePanel();
        };

        saveBoundsTimer.Tick += (_, _) => SaveBounds();
        measureTimer.Tick += (_, _) => MeasurePanel();
        controller.Changed += Refresh;
        controller.ShowPanelRequested += Present;
        controller.HidePanelRequested += HidePanel;
    }

    public void Shutdown()
    {
        quitting = true;
        if (IsVisible)
            SaveBounds();
        saveBoundsTimer.Stop();
        measureTimer.Stop();
        WatchDismissal(false);
        controller.Changed -= Refresh;
        controller.ShowPanelRequested -= Present;
        controller.HidePanelRequested -= HidePanel;
        Close();
    }

    private void Present()
    {
        Refresh();
        controller.PanelLayout.ResetHeightPolicy();
        var saved = controller.Settings.WindowBounds;
        var mouse = controller.Platform.GetCursorPosition();
        var anchor = controller.Anchor;
        var point = controller.Settings.PanelPinned && saved is { } pinned
            ? new PointD(pinned.X, pinned.Y)
            : anchor is { } a ? new PointD(a.X + a.Width / 2, a.Y + a.Height / 2) : mouse;
        currentMonitor = MonitorAt(point);
        if (!OperatingSystem.IsWindows())
            mouse = new PointD(currentMonitor.PhysicalBounds.X + currentMonitor.PhysicalBounds.Width * 0.28,
                currentMonitor.PhysicalBounds.Y + currentMonitor.PhysicalBounds.Height * 0.17);

        var layout = controller.PanelLayout.OpeningFrame(
            anchor is { } rectangle ? LocalPhysicalRect(rectangle, currentMonitor) : null,
            LocalPoint(mouse, currentMonitor), WorkArea(currentMonitor),
            saved is { } prior ? LocalSavedFrame(prior, currentMonitor) : null,
            !controller.IsInput, controller.Settings);
        ApplyFrame(layout);
        UpdateSidebar();
        ShowActivated = controller.IsPreview || controller.IsInput || controller.FollowUpOpen;
        ApplyWindowMode();
        if (!IsVisible)
            Show();
        ApplyWindowMode();
        UpdateBackdrop();
        WatchDismissal(true);
        FocusEditor();
        ScheduleMeasure();
    }

    private void HidePanel()
    {
        contextFlyout?.Hide();
        activeMenu?.Close();
        if (!IsVisible)
            return;
        WatchDismissal(false);
        SaveBounds();
        measureTimer.Stop();
        Hide();
    }

    private void Refresh()
    {
        if (quitting)
            return;

        var sessionId = controller.Session?.SessionId;
        if (presentedSession != sessionId)
        {
            presentedSession = sessionId;
            ResetResultContent();
            contextFlyout?.Hide();
            activeMenu?.Close();
            FollowUpEditor.Text = "";
        }

        bool input = controller.IsInput;
        bool sidebar = controller.Settings.ShowsTopicsInSidebar;
        bool pinned = controller.Settings.PanelPinned;
        bool viewChanged = !hadView || input != wasInput;
        bool sidebarChanged = sidebar != appliedSidebar;
        bool widthChanged = Math.Abs(appliedSidebarWidth - controller.Settings.SidebarWidth) > 0.5;
        bool focusChanged = viewChanged || hadFollowUp != controller.FollowUpOpen ||
            appliedQuestionTopic != controller.FollowUpTopicId;
        bool enteringResult = hadView && wasInput && !input;
        bool windowStyleChanged = viewChanged || focusChanged || pinned != appliedPinned;
        (hadView, wasInput, hadFollowUp, appliedQuestionTopic) = (true, input, controller.FollowUpOpen, controller.FollowUpTopicId);
        (appliedPinned, appliedSidebar, appliedSidebarWidth) = (pinned, sidebar, controller.Settings.SidebarWidth);

        InputView.IsVisible = input;
        ResultView.IsVisible = !input;
        ResultTools.IsVisible = !input;
        SetPinGlyph();
        if (input)
        {
            InputTitle.Text = controller.IsOcrPreview ? "OCR 预览" : "手动输入";
            SourceEditor.Watermark = controller.IsOcrPreview ? "检查缩进和换行，可在这里修改识别结果" : "在此粘贴或输入代码";
            if (viewChanged || appliedInput != controller.InputText)
                SourceEditor.Text = appliedInput = controller.InputText;
            SetMessage(InputMessage, controller.Message);
            OcrSettingsButton.IsVisible = controller.CanOpenOcrSettings;
        }
        else
        {
            ContextButton.Content = controller.ContextEnabled ? "上下文已开启" : "上下文已关闭";
            ContextButton.IsEnabled = controller.Session is not null;
            ToolTip.SetTip(ContextButton, controller.HasContext ? "预览和切换本次会话的完整上下文" : "当前会话没有可用的来源上下文");
            ToolTip.SetShowOnDisabled(ContextButton, true);
            SetSelected(ContextButton, controller.ContextEnabled);
            ServiceName.Text = controller.IsPreview ? "示例服务" : controller.ActiveProfile?.Name ?? "未配置服务";
            ToolTip.SetTip(ServiceBadge, controller.ActiveProfile is { } profile
                ? $"{profile.Name} · {profile.ModelId}" : ServiceName.Text);
            SetSelected(SidebarButton, sidebar);
            ToolTip.SetTip(SidebarButton, sidebar ? "移回页末" : "在侧边栏显示知识点");
            RefreshResultContent();
        }

        RefreshEditorActions();
        if (IsVisible && (viewChanged || sidebarChanged || widthChanged) && currentMonitor.Scale > 0)
        {
            var layout = controller.PanelLayout.ReflowedFrame(Frame(currentMonitor), WorkArea(currentMonitor), !input,
                enteringResult, controller.Settings);
            ApplyFrame(layout);
        }
        if (viewChanged || sidebarChanged || widthChanged)
            UpdateSidebar();
        if (windowStyleChanged)
            ApplyWindowMode();
        if (focusChanged && IsVisible)
            FocusEditor();
        ScheduleMeasure();
    }

    private void RefreshEditorActions()
    {
        SubmitButton.IsEnabled = !controller.IsBusy && !string.IsNullOrWhiteSpace(SourceEditor.Text);
        SendFollowUpButton.IsEnabled = !controller.IsBusy && !string.IsNullOrWhiteSpace(FollowUpEditor.Text);
    }

    private async Task SubmitAsync()
    {
        if (SubmitButton.IsEnabled && SourceEditor.Text is { } source)
            await controller.ExplainManualAsync(source);
    }

    private async Task AskAsync()
    {
        if (!SendFollowUpButton.IsEnabled || FollowUpEditor.Text is not { } question)
            return;
        FollowUpEditor.Text = "";
        await controller.AskFollowUpAsync(question);
    }

    private async void HandleKeyDown(object? sender, KeyEventArgs e)
    {
        bool control = (e.KeyModifiers & KeyModifiers.Control) != 0;
        if (e.Key == Key.Escape || control && e.Key == Key.W)
        {
            if (contextFlyout?.IsOpen == true || activeMenu?.IsOpen == true)
            {
                contextFlyout?.Hide();
                activeMenu?.Close();
            }
            else
                controller.ClosePanel();
            e.Handled = true;
        }
        else if (control && e.Key == Key.Enter && (controller.IsInput || FollowUpEditor.IsFocused))
        {
            e.Handled = true;
            if (controller.IsInput)
                await SubmitAsync();
            else
                await AskAsync();
        }
        else if (e.KeyModifiers == KeyModifiers.None && e.Key is Key.Left or Key.Right &&
            !controller.IsInput && !FollowUpEditor.IsFocused && e.Source is not (SelectableTextBlock or GridSplitter) &&
            IsCardLayout && !syntaxCollapsed && activeMenu?.IsOpen != true && contextFlyout?.IsOpen != true)
        {
            e.Handled = MoveCard(e.Key == Key.Left ? -1 : 1);
        }
    }

    private void FocusEditor()
    {
        TextBox? editor = controller.IsInput ? SourceEditor : controller.FollowUpOpen ? FollowUpEditor : null;
        if (editor is null)
            return;

        ApplyWindowMode(enteringInput: true);
        Dispatcher.UIThread.Post(() =>
        {
            if (!IsVisible || !editor.IsEffectivelyVisible)
                return;
            Activate();
            editor.Focus();
        }, DispatcherPriority.Input);
    }

    private void ApplyWindowMode(bool enteringInput = false)
    {
        bool acceptsInput = controller.IsInput || controller.FollowUpOpen || controller.IsPreview;
        Topmost = controller.Settings.PanelPinned;
        if (!OperatingSystem.IsWindows() || TryGetPlatformHandle() is not { Handle: not 0 } platformHandle)
            return;

        controller.Platform.ConfigureFloatingWindow(platformHandle.Handle, acceptsInput, ActualThemeVariant == ThemeVariant.Dark,
            topmost: Topmost || !acceptsInput);
        if (enteringInput)
            controller.Platform.SetWindowInputMode(platformHandle.Handle, true);
    }

    private void WatchDismissal(bool enabled)
    {
        if (OperatingSystem.IsWindows() && TryGetPlatformHandle() is { Handle: not 0 } handle)
            controller.Platform.SetWindowDismissal(handle.Handle, enabled ? DismissIfTransient : null);
    }

    private void DismissIfTransient()
    {
        if (IsVisible && !controller.Settings.PanelPinned && contextFlyout?.IsOpen != true && activeMenu?.IsOpen != true)
            controller.ClosePanel();
    }

    private void UpdateBackdrop() =>
        Shell.Bind(Border.BackgroundProperty, new DynamicResourceExtension(
            ActualTransparencyLevel == WindowTransparencyLevel.None ? "OpaqueSurface" : "Surface"));

    private void StartMove(object? sender, PointerPressedEventArgs e)
    {
        if (e.Handled || !e.GetCurrentPoint(this).Properties.IsLeftButtonPressed ||
            sender == ToolbarDragArea && e.Source != ToolbarDragArea)
            return;
        BeginMoveDrag(e);
        e.Handled = true;
    }

    private void StartResize(object? sender, PointerPressedEventArgs e)
    {
        if (!e.GetCurrentPoint(this).Properties.IsLeftButtonPressed)
            return;

        const double edge = 5;
        var point = e.GetPosition(this);
        bool left = point.X < edge, right = point.X >= Bounds.Width - edge;
        bool top = point.Y < edge, bottom = point.Y >= Bounds.Height - edge;
        WindowEdge? side = (left, right, top, bottom) switch
        {
            (true, _, true, _) => WindowEdge.NorthWest,
            (_, true, true, _) => WindowEdge.NorthEast,
            (true, _, _, true) => WindowEdge.SouthWest,
            (_, true, _, true) => WindowEdge.SouthEast,
            (true, _, _, _) => WindowEdge.West, (_, true, _, _) => WindowEdge.East,
            (_, _, true, _) => WindowEdge.North, (_, _, _, true) => WindowEdge.South,
            _ => null
        };
        if (side is not { } direction)
            return;
        BeginResizeDrag(direction, e);
        e.Handled = true;
    }

    private MonitorWorkArea MonitorAt(PointD point)
    {
        if (OperatingSystem.IsWindows())
            return controller.Platform.GetMonitorWorkArea(point);

        var screen = Screens.ScreenFromPoint(new PixelPoint((int)point.X, (int)point.Y)) ?? Screens.Primary;
        if (screen is null)
            return new(new RectD(0, 0, 1024, 768), new RectD(0, 0, 1024, 768), 1);
        var work = screen.WorkingArea;
        return new(new RectD(work.X, work.Y, work.Width, work.Height), new RectD(0, 0,
            work.Width / screen.Scaling, work.Height / screen.Scaling), screen.Scaling);
    }

    private PointD WindowPoint() => new(Position.X + ClientSize.Width * RenderScaling / 2,
        Position.Y + ClientSize.Height * RenderScaling / 2);

    private RectD Frame(MonitorWorkArea monitor)
    {
        var position = LocalPoint(new PointD(Position.X, Position.Y), monitor);
        return new(position.X, position.Y, ClientSize.Width, ClientSize.Height);
    }

    private static PointD LocalPoint(PointD position, MonitorWorkArea monitor) =>
        new((position.X - monitor.PhysicalBounds.X) / monitor.Scale, (position.Y - monitor.PhysicalBounds.Y) / monitor.Scale);

    private static RectD LocalPhysicalRect(RectD rectangle, MonitorWorkArea monitor)
    {
        var position = LocalPoint(new PointD(rectangle.X, rectangle.Y), monitor);
        return new(position.X, position.Y, rectangle.Width / monitor.Scale, rectangle.Height / monitor.Scale);
    }

    private static RectD LocalSavedFrame(RectD rectangle, MonitorWorkArea monitor)
    {
        var position = LocalPoint(new PointD(rectangle.X, rectangle.Y), monitor);
        return new(position.X, position.Y, rectangle.Width, rectangle.Height);
    }

    private static RectD WorkArea(MonitorWorkArea monitor) => new(0, 0, monitor.DipBounds.Width, monitor.DipBounds.Height);

    private void ApplyFrame((RectD Frame, double MinimumWidth, double MinimumHeight) layout)
    {
        MinWidth = layout.MinimumWidth;
        MinHeight = layout.MinimumHeight;
        MaxHeight = Math.Max(MinHeight, currentMonitor.DipBounds.Height * 0.8);
        MaxWidth = Math.Max(MinWidth, currentMonitor.DipBounds.Width);
        SetFrame(layout.Frame);
    }

    private void SetFrame(RectD frame)
    {
        Position = new PixelPoint((int)Math.Round(currentMonitor.PhysicalBounds.X + frame.X * currentMonitor.Scale),
            (int)Math.Round(currentMonitor.PhysicalBounds.Y + frame.Y * currentMonitor.Scale));
        Width = frame.Width;
        Height = frame.Height;
    }

    private void ScheduleSave()
    {
        if (!IsVisible)
            return;
        saveBoundsTimer.Stop();
        saveBoundsTimer.Start();
    }

    private void SaveBounds()
    {
        saveBoundsTimer.Stop();
        if (!IsVisible || currentMonitor.Scale == 0 || ClientSize.Width <= 0)
            return;
        var saved = controller.PanelLayout.SavedFrame(Frame(currentMonitor)) with { X = Position.X, Y = Position.Y };
        controller.SaveWindowBounds(saved);
    }

    private void ScheduleMeasure()
    {
        if (!IsVisible || measureTimer.IsEnabled || controller.IsInput || resizingSidebar)
            return;
        measureTimer.Start();
    }

    private void MeasurePanel()
    {
        measureTimer.Stop();
        if (!IsVisible || controller.IsInput || currentMonitor.Scale == 0 || resizingSidebar || IsCardLayout)
            return;

        currentMonitor = MonitorAt(WindowPoint());
        var frame = Frame(currentMonitor);
        double shellHeight = ClientSize.Height - BodyArea.Bounds.Height;
        var bodyHeight = OverviewHost.DesiredSize.Height + shellHeight - 86;
        if (controller.PanelLayout.MeasuredFrame(frame, WorkArea(currentMonitor), bodyHeight, true,
                controller.Mode, controller.Settings.LessonLayout) is { } measured)
            SetFrame(measured);
    }

    private void ResizePreamble()
    {
        CardsPreamble.MaxHeight = Math.Max(52, BodyArea.Bounds.Height * 0.46);
    }

    private void SetPinGlyph()
    {
        string label = controller.Settings.PanelPinned ? "取消置顶" : "图钉置顶";
        if (AutomationProperties.GetName(PinButton) != label)
            SetGlyph(PinButton, label, "M 5,2 L 11,2 L 10,4 L 10,7 L 12,9 L 12,10 L 4,10 L 4,9 L 6,7 L 6,4 Z M 8,10 L 8,15");
        SetSelected(PinButton, controller.Settings.PanelPinned);
    }

    private static void SetGlyph(Button button, string name, string path)
    {
        var icon = new Avalonia.Controls.Shapes.Path
        {
            Data = Geometry.Parse(path), Width = 14, Height = 14, Stretch = Stretch.Uniform, StrokeThickness = 1.45
        };
        icon.Bind(Avalonia.Controls.Shapes.Shape.StrokeProperty, new DynamicResourceExtension("MutedText"));
        button.Content = icon;
        AutomationProperties.SetName(button, name);
        ToolTip.SetTip(button, name);
    }

    private static void SetMessage(TextBlock text, string? message)
    {
        text.Text = message;
        text.IsVisible = !string.IsNullOrWhiteSpace(message);
    }

    private static void SetSelected(Control control, bool selected) => control.Classes.Set("selected", selected);
}
