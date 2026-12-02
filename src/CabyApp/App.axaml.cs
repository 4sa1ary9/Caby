using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using Avalonia.Media;
using Avalonia.Styling;
using CabyApp.Platform;
using CabyApp.Platform.Windows;

namespace CabyApp;

public sealed partial class App : Application
{
    public IPlatformServices? PlatformServices { get; private set; }

    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            var window = new Window { Title = "Caby", Width = 640, Height = 440 };
            if (OperatingSystem.IsWindows())
            {
                PlatformServices = new WindowsPlatformServices();
                window.TransparencyLevelHint =
                    [WindowTransparencyLevel.Mica, WindowTransparencyLevel.AcrylicBlur, WindowTransparencyLevel.None];
                UpdateBackdropBackground(window);
                window.PropertyChanged += (_, change) =>
                {
                    if (change.Property == TopLevel.ActualTransparencyLevelProperty)
                        UpdateBackdropBackground(window);
                };
                window.Opened += (_, _) => ApplyWindowsAppearance(window);
                window.ActualThemeVariantChanged += (_, _) => ApplyWindowsAppearance(window);
            }
            else
                PlatformServices = new StubPlatformServices();

            desktop.MainWindow = window;
            desktop.Exit += (_, _) => PlatformServices?.Dispose();
        }

        base.OnFrameworkInitializationCompleted();
    }

    private static void UpdateBackdropBackground(Window window)
    {
        if (window.ActualTransparencyLevel == WindowTransparencyLevel.None)
            window.ClearValue(Window.BackgroundProperty);
        else
            window.Background = Brushes.Transparent;
    }

    private static void ApplyWindowsAppearance(Window window)
    {
        if (window.TryGetPlatformHandle() is { Handle: not 0 } handle)
            WindowsWindowInterop.ApplyAppearance(handle.Handle, window.ActualThemeVariant == ThemeVariant.Dark, mica: false);
    }
}
