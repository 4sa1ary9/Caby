using Avalonia;
using Avalonia.Controls;
using Avalonia.Styling;
using Avalonia.Threading;
using CabyApp.Platform;
using CabyCore.Models;

namespace CabyApp.Views;

public sealed partial class SelectionBubbleWindow : Window
{
    private readonly IPlatformServices _platform = null!;
    private readonly DispatcherTimer _expiry = new() { Interval = TimeSpan.FromSeconds(5) };
    private Action? _explain;
    private nint _observedHandle;

    public SelectionBubbleWindow()
    {
        InitializeComponent();
        _expiry.Tick += (_, _) => Hide();
        Deactivated += (_, _) => Hide();
        ExplainButton.Click += (_, _) =>
        {
            var explain = _explain;
            Hide();
            explain?.Invoke();
        };
    }

    public SelectionBubbleWindow(IPlatformServices platform) : this() => _platform = platform;

    public void ShowFor(PointD physicalAnchor, Action explain)
    {
        _explain = explain;
        var monitor = _platform.GetMonitorWorkArea(physicalAnchor);
        double gap = 10 * monitor.Scale;
        var bounds = monitor.PhysicalBounds;
        double x = physicalAnchor.X + gap;
        double y = physicalAnchor.Y + gap;
        if (x + Width * monitor.Scale > bounds.Right)
            x = physicalAnchor.X - Width * monitor.Scale - gap;
        if (y + Height * monitor.Scale > bounds.Bottom)
            y = physicalAnchor.Y - Height * monitor.Scale - gap;
        var placed = monitor.PlaceFloatingWindow(new PointD(x, y), Width, Height);
        Position = new PixelPoint((int)Math.Round(placed.X), (int)Math.Round(placed.Y));

        if (TryGetPlatformHandle() is { Handle: not 0 } handle)
            _platform.ConfigureFloatingWindow(handle.Handle, acceptsInput: false, ActualThemeVariant == ThemeVariant.Dark);

        if (!IsVisible)
            Show();
        if (TryGetPlatformHandle() is { Handle: not 0 } shownHandle)
        {
            _observedHandle = shownHandle.Handle;
            _platform.SetWindowDismissal(_observedHandle, () => Hide());
        }

        _expiry.Stop();
        _expiry.Start();
    }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property != IsVisibleProperty || IsVisible)
            return;
        _expiry.Stop();
        _explain = null;
        if (_observedHandle != 0)
        {
            _platform.SetWindowDismissal(_observedHandle, null);
            _observedHandle = 0;
        }
    }
}
