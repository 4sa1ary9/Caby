using CabyCore.Models;

namespace CabyCore.Domain;

public sealed class TeachingPanelLayout
{
    public const double DefaultMainWidth = 500;
    public const double MinimumMainWidth = 380;
    public const double SidebarHandleWidth = 6;
    public const double MinimumSidebarWidth = 275;
    public const double MaximumSidebarWidth = 460;

    private const double DefaultInputHeight = 340;
    private const double DefaultResultHeight = 500;
    private const double MinimumHeight = 180;
    private const double ScreenInset = 6;
    private const double AnchorGap = 8;

    private double _mainWidth = DefaultMainWidth;
    private double? _draggedSidebarWidth;
    private bool _keepsResultHeight;

    public void ResetHeightPolicy() => _keepsResultHeight = false;
    public void PreserveResultHeight() => _keepsResultHeight = true;
    public void ResetSidebarDrag() => _draggedSidebarWidth = null;

    public double DisplayedSidebarWidth(double preferredWidth, double windowWidth) =>
        SidebarWidth(_draggedSidebarWidth ?? preferredWidth, windowWidth);

    public double? DragSidebar(double translation, bool ended, double preferredWidth, double windowWidth)
    {
        double savedWidth = SidebarWidth(preferredWidth, windowWidth);
        double width = SidebarWidth(savedWidth - translation, windowWidth);
        _draggedSidebarWidth = ended ? null : width;
        return ended && width != savedWidth ? width : null;
    }

    public (RectD Frame, double MinimumWidth, double MinimumHeight) OpeningFrame(
        RectD? anchor, PointD mouse, RectD visibleFrame, RectD? savedFrame, bool isResult, DeviceSettings settings)
    {
        savedFrame ??= settings.WindowBounds;
        _mainWidth = Math.Max(MinimumMainWidth, savedFrame?.Width ?? DefaultMainWidth);
        var (width, minimumWidth) = WindowWidths(visibleFrame, isResult, settings);
        double preferredHeight = isResult ? savedFrame?.Height ?? DefaultResultHeight : DefaultInputHeight;
        double height = Math.Min(Math.Max(MinimumHeight, preferredHeight), HeightLimit(visibleFrame));
        double x = anchor?.X ?? mouse.X;
        double above = (anchor?.Y ?? mouse.Y) - height - AnchorGap;
        double below = (anchor?.Bottom ?? mouse.Y) + AnchorGap;
        double top = visibleFrame.Y + Inset(visibleFrame.Height);
        double bottom = visibleFrame.Bottom - Inset(visibleFrame.Height);
        double y = below + height <= bottom || (above < top && bottom - below >= above + height - top)
            ? below : above;

        if (settings.PanelPinned && savedFrame is { } saved)
            (x, y) = (saved.X, saved.Y);

        return (Clamped(new RectD(x, y, width, height), visibleFrame), minimumWidth,
            Math.Min(MinimumHeight, HeightLimit(visibleFrame)));
    }

    public (RectD Frame, double MinimumWidth, double MinimumHeight) ReflowedFrame(
        RectD frame, RectD visibleFrame, bool isResult, bool enteringResult, DeviceSettings settings)
    {
        var (width, minimumWidth) = WindowWidths(visibleFrame, isResult, settings);
        double height = enteringResult ? Math.Max(frame.Height, DefaultResultHeight) : frame.Height;
        return (Clamped(new RectD(frame.X, frame.Y, width, height), visibleFrame), minimumWidth,
            Math.Min(MinimumHeight, HeightLimit(visibleFrame)));
    }

    public RectD? MeasuredFrame(
        RectD frame, RectD visibleFrame, double? resultBodyHeight, bool isResult,
        TeachingMode mode, LessonLayout lessonLayout)
    {
        if (isResult && (_keepsResultHeight || _draggedSidebarWidth is not null ||
            (lessonLayout == LessonLayout.Cards && mode != TeachingMode.LogicOnly)))
            return null;

        double preferredHeight = resultBodyHeight is double bodyHeight ? bodyHeight + 86 : DefaultInputHeight;
        double height = Math.Min(Math.Max(MinimumHeight, preferredHeight), HeightLimit(visibleFrame));
        return Math.Abs(height - frame.Height) > 8
            ? Clamped(new RectD(frame.X, frame.Y, frame.Width, height), visibleFrame) : null;
    }

    public void FinishLiveResize(RectD frame, bool isResult, DeviceSettings settings) =>
        _mainWidth = Math.Max(MinimumMainWidth, frame.Width - SidebarFootprint(frame.Width, isResult, settings));

    public RectD SavedFrame(RectD frame) => new(frame.X, frame.Y, _mainWidth, frame.Height);

    public static RectD Clamped(RectD frame, RectD screen)
    {
        double insetX = Inset(screen.Width);
        double insetY = Inset(screen.Height);
        double width = Math.Clamp(frame.Width, 0, Math.Max(0, screen.Width - 2 * insetX));
        double height = Math.Clamp(frame.Height, 0, HeightLimit(screen));
        double x = screen.X + Math.Clamp(frame.X - screen.X, insetX, Math.Max(insetX, screen.Width - width - insetX));
        double y = screen.Y + Math.Clamp(frame.Y - screen.Y, insetY, Math.Max(insetY, screen.Height - height - insetY));
        return new(x, y, width, height);
    }

    private static double Inset(double length) => Math.Clamp(length / 10, 0, ScreenInset);
    private static double HeightLimit(RectD visibleFrame) => Math.Max(0, visibleFrame.Height * 0.8);

    private static double SidebarWidth(double preferredWidth, double windowWidth)
    {
        double room = windowWidth - MinimumMainWidth - SidebarHandleWidth;
        return room < MinimumSidebarWidth ? 0 :
            Math.Clamp(preferredWidth, MinimumSidebarWidth, Math.Min(MaximumSidebarWidth, room));
    }

    private static double SidebarFootprint(double width, bool isResult, DeviceSettings settings)
    {
        if (!isResult || !settings.ShowsTopicsInSidebar)
            return 0;
        double sidebar = SidebarWidth(settings.SidebarWidth, width);
        return sidebar == 0 ? 0 : sidebar + SidebarHandleWidth;
    }

    private (double Width, double Minimum) WindowWidths(RectD visibleFrame, bool isResult, DeviceSettings settings)
    {
        double available = Math.Max(0, visibleFrame.Width - 2 * Inset(visibleFrame.Width));
        double sidebar = SidebarFootprint(available, isResult, settings);
        double minimumSidebar = sidebar == 0 ? 0 : MinimumSidebarWidth + SidebarHandleWidth;
        return (Math.Min(_mainWidth + sidebar, available), Math.Min(MinimumMainWidth + minimumSidebar, available));
    }
}
