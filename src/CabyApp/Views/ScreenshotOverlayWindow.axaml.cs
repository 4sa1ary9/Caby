using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;
using Avalonia.Platform;
using Avalonia.Threading;
using CabyApp.Platform;
using CabyCore.Models;

namespace CabyApp.Views;

public sealed partial class ScreenshotOverlayWindow : Window
{
    private readonly SelectionShade _shade = new();
    private IPointer? _dragPointer;

    public ScreenshotOverlayWindow()
    {
        InitializeComponent();
        OverlayRoot.Children.Insert(0, _shade);
        OverlayRoot.PointerPressed += (_, e) =>
        {
            if (_dragPointer is not null || !e.GetCurrentPoint(OverlayRoot).Properties.IsLeftButtonPressed)
                return;
            _dragPointer = e.Pointer;
            e.Pointer.Capture(OverlayRoot);
            SelectionStarted?.Invoke();
            e.Handled = true;
        };
        OverlayRoot.PointerMoved += (_, e) =>
        {
            if (e.Pointer == _dragPointer)
                SelectionMoved?.Invoke();
        };
        OverlayRoot.PointerReleased += (_, e) =>
        {
            if (e.Pointer != _dragPointer || e.InitialPressMouseButton != MouseButton.Left)
                return;
            _dragPointer = null;
            e.Pointer.Capture(null);
            SelectionReleased?.Invoke();
            e.Handled = true;
        };
        OverlayRoot.PointerCaptureLost += (_, e) =>
        {
            if (e.Pointer != _dragPointer)
                return;
            _dragPointer = null;
            SelectionAborted?.Invoke();
        };
    }

    private event Action? SelectionStarted;
    private event Action? SelectionMoved;
    private event Action? SelectionReleased;
    private event Action? SelectionAborted;

    public static async Task<RectD?> SelectAsync(IPlatformServices platform, CancellationToken cancellationToken = default)
    {
        if (cancellationToken.IsCancellationRequested)
            return null;

        var first = new ScreenshotOverlayWindow();
        List<ScreenshotOverlayWindow> windows = [first];
        var completion = new TaskCompletionSource<RectD?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var screens = first.Screens.All;
        var desktop = platform.GetVirtualScreenBounds();
        using var cancellation = cancellationToken.Register(() => Dispatcher.UIThread.Post(() => completion.TrySetResult(null)));
        try
        {
            if (screens.Count == 0 || desktop.Width <= 0 || desktop.Height <= 0)
                return null;

            var cursor = platform.GetCursorPosition();
            int initialScreen = 0;
            for (int index = 0; index < screens.Count; index++)
            {
                var screen = screens[index];
                var window = index == 0 ? first : new ScreenshotOverlayWindow();
                if (index != 0)
                    windows.Add(window);
                window.FitScreen(screen);
                if (screen.Bounds.Contains(ToPixelPoint(cursor)))
                    initialScreen = index;
                window.KeyDown += (_, e) =>
                {
                    if (e.Key != Key.Escape)
                        return;
                    e.Handled = true;
                    completion.TrySetResult(null);
                };
                window.Closed += (_, _) => completion.TrySetResult(null);
            }

            PointD origin = default;
            bool dragging = false;
            foreach (var window in windows)
            {
                window.Hint.IsVisible = window == windows[initialScreen];
                window.SelectionStarted += () =>
                {
                    origin = ClampToDesktop(platform.GetCursorPosition(), desktop);
                    dragging = true;
                    Refresh(origin, new RectD(origin.X, origin.Y, 0, 0));
                };
                window.SelectionMoved += () =>
                {
                    if (!dragging)
                        return;
                    var point = ClampToDesktop(platform.GetCursorPosition(), desktop);
                    Refresh(point, SelectionRectangle(origin, point));
                };
                window.SelectionReleased += () =>
                {
                    if (!dragging)
                        return;
                    dragging = false;
                    var selection = SelectionRectangle(origin, ClampToDesktop(platform.GetCursorPosition(), desktop));
                    if (selection is { Width: > 0, Height: > 0 })
                        completion.TrySetResult(selection);
                    else
                        Reset();
                };
                window.SelectionAborted += () =>
                {
                    dragging = false;
                    Reset();
                };
                window.Show();
            }
            windows[initialScreen].Activate();

            return await completion.Task;

            void Refresh(PointD point, RectD selection)
            {
                for (int index = 0; index < windows.Count; index++)
                {
                    var window = windows[index];
                    window.Hint.IsVisible = false;
                    window.UpdateSelection(selection, point, screens[index].Bounds.Contains(ToPixelPoint(point)));
                }
            }

            void Reset()
            {
                foreach (var window in windows)
                    window.UpdateSelection(default, default, showSize: false);
                windows[initialScreen].Hint.IsVisible = true;
            }
        }
        finally
        {
            foreach (var window in windows)
                if (window.IsVisible || window.TryGetPlatformHandle() is not null)
                    window.Close();
        }
    }

    private void FitScreen(Screen screen)
    {
        Position = screen.Bounds.Position;
        Width = screen.Bounds.Width / screen.Scaling;
        Height = screen.Bounds.Height / screen.Scaling;
    }

    private void UpdateSelection(RectD selection, PointD cursor, bool showSize)
    {
        var origin = this.PointToClient(ToPixelPoint(new PointD(selection.X, selection.Y)));
        var end = this.PointToClient(ToPixelPoint(new PointD(selection.Right, selection.Bottom)));
        _shade.Selection = new Rect(origin, end);
        _shade.InvalidateVisual();
        SizeBadge.IsVisible = showSize;
        if (!showSize)
            return;
        SizeText.Text = $"{selection.Width:0} × {selection.Height:0} px";
        SizeBadge.Measure(Size.Infinity);
        var point = this.PointToClient(ToPixelPoint(cursor));
        double width = SizeBadge.DesiredSize.Width;
        double height = SizeBadge.DesiredSize.Height;
        double x = point.X + 14;
        double y = point.Y + 14;
        if (x + width + 6 > Bounds.Width)
            x = point.X - width - 14;
        if (y + height + 6 > Bounds.Height)
            y = point.Y - height - 14;
        Canvas.SetLeft(SizeBadge, Math.Clamp(x, 0, Math.Max(0, Bounds.Width - width)));
        Canvas.SetTop(SizeBadge, Math.Clamp(y, 0, Math.Max(0, Bounds.Height - height)));
    }

    private static PointD ClampToDesktop(PointD point, RectD desktop) =>
        new(Math.Clamp(point.X, desktop.X, desktop.Right), Math.Clamp(point.Y, desktop.Y, desktop.Bottom));

    private static RectD SelectionRectangle(PointD start, PointD end) =>
        new(Math.Min(start.X, end.X), Math.Min(start.Y, end.Y), Math.Abs(start.X - end.X), Math.Abs(start.Y - end.Y));

    private static PixelPoint ToPixelPoint(PointD point) => new((int)point.X, (int)point.Y);

    private sealed class SelectionShade : Control
    {
        private static readonly IBrush Shade = new SolidColorBrush(Color.FromUInt32(0x7A121C2D));
        private static readonly IBrush Fill = new SolidColorBrush(Color.FromUInt32(0x145B9EFF));
        private static readonly Pen Edge = new(new SolidColorBrush(Color.FromUInt32(0xFF71ADFF)), 1.5);
        internal Rect Selection { get; set; }

        public SelectionShade() => IsHitTestVisible = false;

        public override void Render(DrawingContext context)
        {
            var bounds = new Rect(Bounds.Size);
            var visible = bounds.Intersect(Selection);
            if (visible.Width <= 0 || visible.Height <= 0)
            {
                context.FillRectangle(Shade, bounds);
                return;
            }
            context.FillRectangle(Shade, new Rect(0, 0, bounds.Width, visible.Top));
            context.FillRectangle(Shade, new Rect(0, visible.Bottom, bounds.Width, bounds.Bottom - visible.Bottom));
            context.FillRectangle(Shade, new Rect(0, visible.Top, visible.Left, visible.Height));
            context.FillRectangle(Shade, new Rect(visible.Right, visible.Top, bounds.Right - visible.Right, visible.Height));
            context.DrawRectangle(Fill, Edge, Selection);
        }
    }
}
