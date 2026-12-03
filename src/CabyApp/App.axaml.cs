using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using Avalonia.Threading;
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
            string[] args = desktop.Args ?? [];
            string? previewWindow = args.FirstOrDefault(arg => arg is "--preview-demo" or "--preview-settings"
                or "--preview-library" or "--preview-onboarding");
            bool preview = previewWindow is not null;
            IPlatformServices platform = OperatingSystem.IsWindows() && !preview
                ? new WindowsPlatformServices()
                : new StubPlatformServices();
            var controller = new CabyController(platform,
                token => ScreenshotOverlayWindow.SelectAsync(platform, token), preview);
            TeachingPanelWindow? panel = null;
            SelectionBubbleWindow? bubble = null;
            SettingsWindow? settings = null;
            KnowledgeLibraryWindow? library = null;
            HistoryWindow? history = null;
            OnboardingWindow? onboarding = null;

            controller.ShowPanelRequested += () =>
            {
                bubble?.Hide();
                panel ??= new TeachingPanelWindow(controller, AppIconFactory.Bitmap, AppIconFactory.Icon);
                panel.Present();
            };
            controller.HidePanelRequested += () =>
            {
                if (panel is not { } closing)
                    return;
                closing.HidePanel();
                Dispatcher.UIThread.Post(() =>
                {
                    if (panel == closing && !closing.IsVisible)
                    {
                        panel = null;
                        closing.Shutdown();
                    }
                });
            };
            controller.SelectionBubbleRequested += (anchor, snapshot) =>
            {
                if (bubble is null)
                {
                    var window = new SelectionBubbleWindow(platform);
                    window.Closed += (_, _) => bubble = null;
                    window.PropertyChanged += (_, change) =>
                    {
                        if (change.Property == Visual.IsVisibleProperty && !window.IsVisible)
                            Dispatcher.UIThread.Post(() =>
                            {
                                if (bubble == window && !window.IsVisible)
                                    window.Close();
                            });
                    };
                    bubble = window;
                }
                bubble.ShowFor(anchor, () => _ = controller.ExplainSelectionAsync(snapshot));
            };
            controller.OpenSettingsRequested += () => OpenSettings();
            controller.OpenKnowledgeLibraryRequested += () =>
            {
                if (library is null)
                {
                    library = new KnowledgeLibraryWindow(controller) { Icon = AppIconFactory.Icon };
                    library.Closed += (_, _) => library = null;
                }
                PresentWindow(library);
            };
            controller.OpenHistoryRequested += () =>
            {
                if (history is null)
                {
                    history = new HistoryWindow(controller) { Icon = AppIconFactory.Icon };
                    history.Closed += (_, _) => history = null;
                }
                PresentWindow(history);
            };
            controller.OpenOnboardingRequested += () =>
            {
                if (onboarding is null)
                {
                    onboarding = new OnboardingWindow(controller) { Icon = AppIconFactory.Icon };
                    onboarding.Closed += (_, _) => onboarding = null;
                    onboarding.OpenServiceSettingsRequested += () => OpenSettings(services: true);
                }
                PresentWindow(onboarding);
            };

            var tray = CreateTray(controller, desktop);
            TrayIcon.SetIcons(this, new TrayIcons { tray });

            desktop.Exit += (_, _) =>
            {
                tray.Dispose();
                bubble?.Close();
                panel?.Shutdown();
                panel = null;
                onboarding?.Close();
                settings?.Close();
                library?.Close();
                history?.Close();
                controller.Dispose();
            };

            controller.Initialize();
            if (preview)
            {
                if (args.Contains("--preview-light", StringComparer.Ordinal))
                    controller.SetTheme(Theme.Light);
                else if (args.Contains("--preview-dark", StringComparer.Ordinal))
                    controller.SetTheme(Theme.Dark);
                switch (previewWindow)
                {
                    case "--preview-settings": controller.RequestSettings(); break;
                    case "--preview-library": controller.RequestKnowledgeLibrary(); break;
                    case "--preview-onboarding": controller.RequestOnboarding(); break;
                    default: controller.ShowPreviewDemo(); break;
                }
            }
            else if (!controller.Settings.OnboardingCompleted)
                controller.RequestOnboarding();

            if (args is ["--measure-ready-event", var eventName])
                Dispatcher.UIThread.Post(() =>
                {
                    if (OperatingSystem.IsWindows() && EventWaitHandle.TryOpenExisting(eventName, out var ready))
                    {
                        using (ready)
                            ready.Set();
                    }
                }, DispatcherPriority.ApplicationIdle);

            void OpenSettings(bool services = false)
            {
                if (settings is null)
                {
                    settings = new SettingsWindow(controller) { Icon = AppIconFactory.Icon };
                    settings.Closed += (_, _) => settings = null;
                }
                if (services)
                    settings.ShowServices();
                PresentWindow(settings);
            }
        }

        base.OnFrameworkInitializationCompleted();
    }

    private static void PresentWindow(Window window)
    {
        if (!window.IsVisible)
            window.Show();
        if (window.WindowState == WindowState.Minimized)
            window.WindowState = WindowState.Normal;
        window.Activate();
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
