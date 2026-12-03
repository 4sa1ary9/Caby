using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using CabyApp.Platform;
using CabyApp.Platform.Windows;
using CabyApp.Styling;
using CabyApp.Views;
using CabyCore.Models;

namespace CabyApp;

public sealed partial class App : Application
{
    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            desktop.ShutdownMode = ShutdownMode.OnExplicitShutdown;
            bool preview = desktop.Args?.Contains("--preview-demo", StringComparer.Ordinal) == true;
            IPlatformServices platform = OperatingSystem.IsWindows() && !preview
                ? new WindowsPlatformServices()
                : new StubPlatformServices();
            var controller = new CabyController(platform,
                token => ScreenshotOverlayWindow.SelectAsync(platform, token), preview);
            var panel = new TeachingPanelWindow(controller, AppIconFactory.Bitmap, AppIconFactory.Icon);
            SelectionBubbleWindow? bubble = null;

            controller.ShowPanelRequested += () => bubble?.Hide();
            controller.SelectionBubbleRequested += (anchor, snapshot) =>
            {
                bubble ??= new SelectionBubbleWindow(platform);
                bubble.ShowFor(anchor, () => _ = controller.ExplainSelectionAsync(snapshot));
            };
            var tray = CreateTray(controller, desktop);
            TrayIcon.SetIcons(this, new TrayIcons { tray });

            desktop.Exit += (_, _) =>
            {
                tray.Dispose();
                bubble?.Close();
                panel.Shutdown();
                controller.Dispose();
            };

            controller.Initialize();
            if (preview)
            {
                if (desktop.Args?.Contains("--preview-light", StringComparer.Ordinal) == true)
                    controller.SetTheme(Theme.Light);
                else if (desktop.Args?.Contains("--preview-dark", StringComparer.Ordinal) == true)
                    controller.SetTheme(Theme.Dark);
                controller.ShowPreviewDemo();
            }
        }

        base.OnFrameworkInitializationCompleted();
    }

    private static TrayIcon CreateTray(CabyController controller, IClassicDesktopStyleApplicationLifetime desktop)
    {
        var menu = new NativeMenu();
        Add("划词解释", () => _ = controller.ExplainSelectionAsync());
        Add("手动输入", controller.ShowManualInput);
        Add("截图教学", () => _ = controller.StartScreenshotOcrAsync());
        menu.Items.Add(new NativeMenuItemSeparator());
        Add("我的知识库", controller.RequestKnowledgeLibrary);
        Add("历史记录", controller.RequestHistory);
        Add("设置…", controller.RequestSettings);
        menu.Items.Add(new NativeMenuItemSeparator());
        Add("退出", () => desktop.Shutdown());

        var tray = new TrayIcon
        {
            Icon = AppIconFactory.Icon,
            ToolTipText = "Caby",
            Menu = menu,
            IsVisible = true
        };
        tray.Clicked += (_, _) => controller.ShowRecent();
        return tray;

        void Add(string title, Action action)
        {
            var item = new NativeMenuItem(title);
            item.Click += (_, _) => action();
            menu.Items.Add(item);
        }
    }
}
