using System.ComponentModel;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using CabyApp.Platform;
using CabyApp.Styling;
using CabyCore.Domain;
using CabyCore.Models;
using CabyCore.Network;
using Microsoft.Data.Sqlite;
using AppTheme = CabyCore.Models.Theme;

namespace CabyApp.Views;

public partial class SettingsWindow : Window
{
    private static readonly string[] PageNames = ["通用", "快捷键", "服务", "教学", "数据"];
    private static readonly string[] PageDescriptions =
    [
        "管理外观、开机启动和 Windows 集成。",
        "为三种教学入口录制全局快捷键。",
        "",
        "调整讲解方式和发送给服务的上下文。",
        "迁移知识库、恢复备份并管理本机记录。"
    ];

    private static readonly (HotKeyAction Action, string Title, string Description, HotKeySpec Default)[] HotKeys =
    [
        (HotKeyAction.ExplainSelection, "划词教学", "讲解其他应用中选中的代码。", HotKeySpec.DefaultExplainSelection),
        (HotKeyAction.ManualInput, "手动输入", "打开教学输入窗口，粘贴或键入代码。", HotKeySpec.DefaultManualInput),
        (HotKeyAction.ScreenshotOcr, "截图教学", "框选屏幕区域，识别并编辑代码。", HotKeySpec.DefaultScreenshotOcr)
    ];

    private readonly CabyController controller = null!;
    private readonly Button[] navigation = [];
    private readonly CancellationTokenSource lifetime = new();
    private readonly Dictionary<HotKeyAction, (Button Button, TextBlock Status)> shortcutRows = [];
    private HotKeyAction? recording;
    private int pageIndex = -1;

    public SettingsWindow() => InitializeComponent();

    public SettingsWindow(CabyController controller) : this()
    {
        this.controller = controller;
        BrandIcon.Source = AppIconFactory.Bitmap;
        VersionText.Text = $"v{typeof(SettingsWindow).Assembly.GetName().Version?.ToString(3) ?? "1.0.0"}";
        navigation = PageNames.Select((name, index) => ActionButton(name, () => ShowPage(index), "capsule")).ToArray();
        foreach (var item in navigation)
        {
            item.HorizontalAlignment = HorizontalAlignment.Stretch;
            item.HorizontalContentAlignment = HorizontalAlignment.Left;
            item.Padding = new Thickness(13, 7);
            NavigationButtons.Children.Add(item);
        }
        AddHandler(KeyDownEvent, RecordShortcut, RoutingStrategies.Tunnel);
        Deactivated += (_, _) => StopRecording();
        Activated += (_, _) =>
        {
            if (pageIndex == 0)
                RefreshEnvironmentStatus();
        };
        Closed += (_, _) =>
        {
            StopRecording();
            lifetime.Cancel();
            lifetime.Dispose();
        };
        ShowPage(0);
    }

    public void ShowServices() => ShowPage(2);

    private void ShowPage(int index)
    {
        if (pageIndex == index)
            return;
        StopRecording();
        serviceRequest?.Cancel();
        environmentStatus = null;
        shortcutRows.Clear();
        pageIndex = index;
        Report("");
        for (int i = 0; i < navigation.Length; i++)
            navigation[i].Classes.Set("selected", i == index);
        PageTitle.Text = PageNames[index];
        PageSubtitle.Text = PageDescriptions[index];
        PageContent.Content = index switch
        {
            0 => Scroll(GeneralPage()),
            1 => Scroll(ShortcutsPage()),
            2 => ServicesPage(),
            3 => Scroll(TeachingPage()),
            _ => Scroll(DataPage())
        };
        if (index == 2)
            RefreshServiceStatus();
    }

    private TextBlock? environmentStatus;

    private StackPanel GeneralPage()
    {
        bool autoStart = Execute(controller.Platform.IsAutoStartEnabled) ?? false;
        var startup = Toggle("开机自启", autoStart, () => Execute(() => controller.ChangeAutoStart(!autoStart),
            () => autoStart = !autoStart));
        startup.IsEnabled = controller.Platform.Capabilities.AutoStart;
        bool iconEnabled = controller.Settings.ShowsSelectionIcon;
        var selection = Toggle("划词后显示教学小图标", iconEnabled, () => Execute(() => controller.ChangeSelectionIcon(!iconEnabled),
            () => iconEnabled = !iconEnabled));
        selection.IsEnabled = controller.Platform.Capabilities.SelectionBubble;
        environmentStatus = Label("", "muted");
        RefreshEnvironmentStatus();
        var languageSettings = ActionButton("打开 Windows 语言设置", () =>
        {
            if (!controller.Platform.OpenWindowsOcrSettings())
                Report("无法打开 Windows 语言设置。请手动打开「设置 → 时间和语言 → 语言和区域」。");
        });
        languageSettings.IsEnabled = controller.Platform.Capabilities.ScreenshotOcr;
        return Stack(
            Card("启动与划词", startup, selection),
            Card("外观", Segment(new[] { ("跟随系统", AppTheme.System), ("浅色", AppTheme.Light), ("深色", AppTheme.Dark) },
                controller.Settings.Theme, theme => Execute(() => controller.SaveDeviceSettings(controller.Settings with { Theme = theme })))),
            Card("Windows 环境", environmentStatus, languageSettings),
            Card("学习画像", Label("调整开发者身份、主力语言与初始语法熟练度。", "muted"),
                ActionButton("重新打开引导", controller.RequestOnboarding)));
    }

    private void RefreshEnvironmentStatus()
    {
        if (environmentStatus is null)
            return;
        var capabilities = controller.Platform.Capabilities;
        var registered = HotKeys.Count(item => !controller.GetHotKey(item.Action).IsEmpty
            && !controller.HotKeyErrors.ContainsKey(item.Action));
        string hotKeys = !capabilities.GlobalHotKeys ? "当前系统不支持全局快捷键。"
            : $"已注册 {registered} 个全局快捷键。"
              + (controller.HotKeyErrors.Count > 0 ? "请在「快捷键」页查看冲突。" : "");
        environmentStatus.Text = $"{hotKeys}\n{controller.Platform.GetOcrStatus()}";
    }

    private StackPanel ShortcutsPage()
    {
        shortcutRows.Clear();
        var sections = Stack();
        foreach (var shortcut in HotKeys)
        {
            var status = Label("", "muted");
            var button = ActionButton("", () => StartRecording(shortcut.Action), "capsule", "selected");
            shortcutRows.Add(shortcut.Action, (button, status));
            var clear = ActionButton("清除", () => ApplyShortcut(shortcut.Action, default));
            var reset = ActionButton("恢复默认", () => ApplyShortcut(shortcut.Action, shortcut.Default));
            clear.IsEnabled = reset.IsEnabled = controller.Platform.Capabilities.GlobalHotKeys || controller.IsPreview;
            sections.Children.Add(Card(shortcut.Title, Label(shortcut.Description, "muted"), Row(button, clear, reset), status));
        }
        RefreshShortcutRows();
        return sections;
    }

    private void StartRecording(HotKeyAction action)
    {
        recording = action;
        controller.InterceptHotKey = InterceptShortcut;
        Report("");
        RefreshShortcutRows();
    }

    private void StopRecording()
    {
        if (recording is null)
            return;
        recording = null;
        controller.InterceptHotKey = null;
        RefreshShortcutRows();
    }

    private bool InterceptShortcut(HotKeyAction action)
    {
        if (recording is not { } current)
            return false;
        ApplyShortcut(current, controller.GetHotKey(action));
        return true;
    }

    private void RecordShortcut(object? sender, KeyEventArgs e)
    {
        if (recording is not { } action)
            return;
        e.Handled = true;
        if (e.Key == Key.Escape && e.KeyModifiers == KeyModifiers.None)
        {
            StopRecording();
            return;
        }
        if (e.Key is Key.LeftAlt or Key.RightAlt or Key.LeftCtrl or Key.RightCtrl or Key.LeftShift
            or Key.RightShift or Key.LWin or Key.RWin)
            return;

        var combination = string.Concat(
            e.KeyModifiers.HasFlag(KeyModifiers.Control) ? "Ctrl+" : "",
            e.KeyModifiers.HasFlag(KeyModifiers.Alt) ? "Alt+" : "",
            e.KeyModifiers.HasFlag(KeyModifiers.Shift) ? "Shift+" : "",
            e.KeyModifiers.HasFlag(KeyModifiers.Meta) ? "Win+" : "",
            e.Key switch
            {
                >= Key.D0 and <= Key.D9 => ((int)e.Key - (int)Key.D0).ToString(),
                Key.Return => "Enter",
                _ => e.Key.ToString()
            });
        if (!HotKeySpec.TryParse(combination, out var shortcut) || shortcut.IsEmpty)
        {
            shortcutRows[action].Status.Text = "请按修饰键和字母、数字或受支持的功能键。按 Esc 取消。";
            return;
        }
        ApplyShortcut(action, shortcut);
    }

    private void ApplyShortcut(HotKeyAction action, HotKeySpec key)
    {
        if (!Execute(() =>
        {
            var error = controller.ChangeHotKey(action, key);
            if (error is not null)
                throw new InvalidOperationException(error);
        }))
        {
            shortcutRows[action].Status.Text = OperationStatus.Text;
            return;
        }
        StopRecording();
        RefreshShortcutRows();
        Report(key.IsEmpty ? "已清除快捷键。" : $"已保存 {key}。");
    }

    private void RefreshShortcutRows()
    {
        bool available = controller.Platform.Capabilities.GlobalHotKeys;
        foreach (var (action, (button, status)) in shortcutRows)
        {
            var key = controller.GetHotKey(action);
            var active = recording == action;
            button.Content = active ? "等待按键…" : key.IsEmpty ? "录制快捷键" : $"录制 · {key}";
            button.IsEnabled = available || controller.IsPreview;
            status.Text = active ? "按下组合键。按 Esc 取消。" :
                controller.HotKeyErrors.GetValueOrDefault(action) ?? (controller.IsPreview ? "预览中不会注册系统快捷键。" :
                    !available ? "当前系统不支持全局快捷键。" : key.IsEmpty ? "未设置" : "已注册");
        }
    }

    private StackPanel TeachingPage()
    {
        var lang = Editor(controller.Knowledge.TeachingLanguage, "例如：简体中文");
        var english = Toggle("保留英文术语", controller.Knowledge.KeepsEnglishTerms,
            () => Execute(() => controller.SaveKnowledge(controller.Knowledge with { KeepsEnglishTerms = !controller.Knowledge.KeepsEnglishTerms })));
        var context = Toggle("默认开启完整上下文", controller.Settings.ReadsContext,
            () => Execute(() => controller.SaveDeviceSettings(controller.Settings with { ReadsContext = !controller.Settings.ReadsContext })));
        var sidebar = Toggle("在侧边栏显示本次知识点", controller.Settings.ShowsTopicsInSidebar,
            () => Execute(() => controller.SaveDeviceSettings(controller.Settings with { ShowsTopicsInSidebar = !controller.Settings.ShowsTopicsInSidebar })));
        return Stack(
            Card("语言与术语", Field("讲解语言", lang), ActionButton("保存讲解语言", () => Execute(() =>
            {
                var language = lang.Text?.Trim();
                if (string.IsNullOrWhiteSpace(language))
                    throw new InvalidOperationException("请填写讲解语言。");
                controller.SaveKnowledge(controller.Knowledge with { TeachingLanguage = language });
                Report("已保存讲解语言。");
            })), english),
            Card("默认教学模式", Segment(new[]
                {
                    ("逻辑概览", TeachingMode.LogicOnly), ("逻辑 + 语法", TeachingMode.LogicAndSyntax), ("仅语法", TeachingMode.SyntaxOnly)
                }, controller.Settings.DefaultMode,
                mode => Execute(() => controller.SaveDeviceSettings(controller.Settings with { DefaultMode = mode })))),
            Card("自动推导后的教学策略", Segment(new[]
                {
                    ("完全跳过", InheritancePolicy.SkipAll), ("仅跳过概念", InheritancePolicy.BriefSyntax)
                }, controller.Knowledge.InheritancePolicy,
                policy => Execute(() => controller.SaveKnowledge(controller.Knowledge with { InheritancePolicy = policy })))),
            Card("上下文与布局", context, Label("启用后，向当前活动服务发送选区及可取得的来源上下文。", "muted"), sidebar));
    }

    private bool Execute(Action action, Action? onSuccess = null)
    {
        try
        {
            Report("");
            action();
            onSuccess?.Invoke();
            return true;
        }
        catch (Exception error) when (CanDisplayError(error))
        {
            Report(error.Message);
            return false;
        }
    }

    private T? Execute<T>(Func<T> action) where T : struct
    {
        T? value = null;
        Execute(() => { value = action(); });
        return value;
    }

    private static bool CanDisplayError(Exception error) => error is DataStoreException or MasteryRuleException or SqliteException
        or IOException or UnauthorizedAccessException or Win32Exception or LlmClientException or InvalidOperationException;

    private void Report(string? message)
    {
        OperationStatus.Text = message;
        OperationStatus.IsVisible = !string.IsNullOrWhiteSpace(message);
    }

    private static Button ActionButton(string label, Action action, params string[] classes)
    {
        var button = new Button { Content = label };
        button.Classes.AddRange(classes);
        button.Click += (_, _) => action();
        return button;
    }

    private static Button AsyncButton(string label, Func<Task> action, params string[] classes)
    {
        var button = new Button { Content = label };
        button.Classes.AddRange(classes);
        button.Click += async (_, _) =>
        {
            button.IsEnabled = false;
            try { await action(); }
            finally { button.IsEnabled = true; }
        };
        return button;
    }

    private static CheckBox Toggle(string label, bool value, Func<bool> change)
    {
        var toggle = new CheckBox { Content = label, IsChecked = value };
        toggle.Click += (_, _) =>
        {
            if (!change())
                toggle.IsChecked = toggle.IsChecked != true;
        };
        return toggle;
    }

    private static WrapPanel Segment<T>(IReadOnlyList<(string Label, T Value)> values, T current, Func<T, bool> change)
        where T : struct, Enum
    {
        var row = Row();
        foreach (var (label, value) in values)
        {
            var button = ActionButton(label, () =>
            {
                if (!change(value))
                    return;
                for (int i = 0; i < values.Count; i++)
                    row.Children[i].Classes.Set("selected", EqualityComparer<T>.Default.Equals(values[i].Value, value));
            }, "capsule");
            button.Classes.Set("selected", EqualityComparer<T>.Default.Equals(value, current));
            row.Children.Add(button);
        }
        return row;
    }

    private static TextBlock Label(string text, params string[] classes)
    {
        var label = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap };
        label.Classes.AddRange(classes);
        return label;
    }

    private static TextBox Editor(string? text, string? placeholder = null)
    {
        var input = new TextBox { Text = text, Watermark = placeholder };
        LocalTextMenus.Attach(input);
        return input;
    }

    private static StackPanel Field(string label, Control editor)
    {
        AutomationProperties.SetName(editor, label);
        return new StackPanel { Spacing = 4, Children = { Label(label, "section"), editor } };
    }

    private static Border Card(string? heading, params Control[] content)
    {
        var stack = Stack();
        if (heading is not null)
            stack.Children.Add(Label(heading, "section"));
        stack.Children.AddRange(content);
        return new Border { Classes = { "card" }, Padding = new Thickness(12), Child = stack };
    }

    private static StackPanel Stack(params Control[] content)
    {
        var stack = new StackPanel { Spacing = 9 };
        stack.Children.AddRange(content);
        return stack;
    }

    private static WrapPanel Row(params Control[] content)
    {
        var row = new WrapPanel { ItemSpacing = 5, LineSpacing = 5 };
        row.Children.AddRange(content);
        return row;
    }

    private static ScrollViewer Scroll(Control content) => new()
    {
        Content = content, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
    };
}
