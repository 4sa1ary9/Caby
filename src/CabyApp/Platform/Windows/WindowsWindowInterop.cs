using System.ComponentModel;
using System.Runtime.InteropServices;
using CabyCore.Models;
using static CabyApp.Platform.Windows.Win32Native;

namespace CabyApp.Platform.Windows;

internal static class WindowsWindowInterop
{
    internal static PointD GetCursorPosition()
    {
        if (GetCursorPos(out var point) == 0)
            throw new Win32Exception(Marshal.GetLastPInvokeError());
        return new PointD(point.X, point.Y);
    }

    internal static RectD GetVirtualScreenBounds() => new(
        GetSystemMetrics(SmXVirtualScreen), GetSystemMetrics(SmYVirtualScreen),
        GetSystemMetrics(SmCxVirtualScreen), GetSystemMetrics(SmCyVirtualScreen));

    internal static MonitorWorkArea GetMonitorWorkArea(PointD point)
    {
        nint monitor = MonitorFromPoint(new Point((int)point.X, (int)point.Y), MonitorDefaultToNearest);
        var info = new MonitorInfo { Size = (uint)Marshal.SizeOf<MonitorInfo>() };
        if (GetMonitorInfo(monitor, ref info) == 0)
            throw new Win32Exception(Marshal.GetLastPInvokeError());

        double scale = GetDpiForMonitor(monitor, 0, out var dpiX, out _) >= 0 && dpiX > 0 ? dpiX / 96d : 1;
        var work = new RectD(info.Work.Left, info.Work.Top,
            info.Work.Right - info.Work.Left, info.Work.Bottom - info.Work.Top);

        // A mixed-DPI desktop has no single DIP origin. These coordinates are local to the monitor.
        var dip = new RectD((work.X - info.Monitor.Left) / scale, (work.Y - info.Monitor.Top) / scale,
            work.Width / scale, work.Height / scale);
        return new MonitorWorkArea(work, dip, scale);
    }

    internal static void ConfigureFloatingWindow(nint hwnd, bool acceptsInput, bool darkMode, bool topmost, bool mica)
    {
        int style = ReadExtendedStyle(hwnd) | WsExToolWindow;
        WriteExtendedStyle(hwnd, acceptsInput ? style & ~WsExNoActivate : style | WsExNoActivate);
        if (SetWindowPos(hwnd, topmost ? -1 : -2, 0, 0, 0, 0,
            SwpNoMove | SwpNoSize | SwpNoActivate | SwpFrameChanged) == 0)
            throw new Win32Exception(Marshal.GetLastPInvokeError());
        ApplyAppearance(hwnd, darkMode, mica);
    }

    internal static void ApplyAppearance(nint hwnd, bool darkMode, bool mica)
    {
        int dark = darkMode ? 1 : 0, corner = DwmRound, backdrop = DwmMainWindowBackdrop;
        DwmSetWindowAttribute(hwnd, DwmUseImmersiveDarkMode, in dark, sizeof(int));
        DwmSetWindowAttribute(hwnd, DwmWindowCornerPreference, in corner, sizeof(int));
        if (mica)
            DwmSetWindowAttribute(hwnd, DwmSystemBackdropType, in backdrop, sizeof(int));
    }

    internal static bool SetWindowInputMode(nint hwnd, bool acceptsInput)
    {
        int style = ReadExtendedStyle(hwnd);
        WriteExtendedStyle(hwnd, acceptsInput ? style & ~WsExNoActivate : style | WsExNoActivate);
        if (SetWindowPos(hwnd, 0, 0, 0, 0, 0,
            SwpNoMove | SwpNoSize | SwpNoZOrder | SwpNoActivate | SwpFrameChanged) == 0)
            throw new Win32Exception(Marshal.GetLastPInvokeError());
        return !acceptsInput || SetForegroundWindow(hwnd) != 0;
    }

    private static int ReadExtendedStyle(nint hwnd)
    {
        int style = GetWindowLong(hwnd, GwlExStyle);
        if (style == 0 && Marshal.GetLastPInvokeError() is int error and not 0)
            throw new Win32Exception(error);
        return style;
    }

    private static void WriteExtendedStyle(nint hwnd, int style)
    {
        if (SetWindowLong(hwnd, GwlExStyle, style) == 0 && Marshal.GetLastPInvokeError() is int error and not 0)
            throw new Win32Exception(error);
    }
}
