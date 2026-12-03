using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using CabyCore.Models;
using static CabyApp.Platform.Windows.Win32Native;

namespace CabyApp.Platform.Windows;

[SupportedOSPlatform("windows")]
internal sealed unsafe class WindowsInteractionMonitor : IDisposable
{
    private const nuint SelectionTimer = 1;
    [ThreadStatic] private static WindowsInteractionMonitor? _current;
    private readonly WindowsMessageThread _thread;
    private readonly CancellationTokenSource _lifetime = new();
    private readonly Action<nint> _onInteraction;
    private nint _hook, _foregroundHook, _hwnd, _target;
    private long _probeAfter;
    private Point _down, _previousDown, _released;
    private uint _previousClickTime;
    private bool _pressed, _doubleClick, _dragged, _previousClick;

    internal WindowsInteractionMonitor(Action<PointD, nint, CancellationToken> onGesture, Action<nint> onInteraction)
    {
        _onInteraction = onInteraction;
        var token = _lifetime.Token;
        _thread = new("Caby 浮窗交互", (hwnd, message) =>
        {
            if (message.Id == WmTimer && message.Hwnd == hwnd && message.WParam == SelectionTimer)
            {
                if (Environment.TickCount64 < _probeAfter)
                    return;
                KillTimer(hwnd, SelectionTimer);
                PointD point = new(_released.X, _released.Y);
                nint target = _target;
                _target = 0;
                if (target != 0 && !token.IsCancellationRequested)
                    _ = Task.Run(() => onGesture(point, target, token), token);
            }
        }, hwnd =>
        {
            KillTimer(hwnd, SelectionTimer);
            if (_hook != 0)
                UnhookWindowsHookEx(_hook);
            if (_foregroundHook != 0)
                UnhookWinEvent(_foregroundHook);
            _current = null;
        });

        try
        {
            _thread.Invoke(hwnd =>
            {
                _hwnd = hwnd;
                _current = this;
                _hook = SetWindowsHookEx(WhMouseLl, &MouseHook, GetModuleHandle(null), 0);
                if (_hook == 0)
                    throw new Win32Exception(Marshal.GetLastPInvokeError());
                _foregroundHook = SetWinEventHook(EventSystemForeground, EventSystemForeground, 0, &ForegroundChanged, 0, 0, 0);
                if (_foregroundHook == 0)
                    throw new Win32Exception(Marshal.GetLastPInvokeError());
                return true;
            });
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    internal volatile bool TrackSelection;
    internal volatile bool TrackDismissal;

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvStdcall)])]
    private static void ForegroundChanged(nint _, uint eventType, nint hwnd, int objectId, int childId, uint thread, uint time)
    {
        if (hwnd != 0 && _current is { TrackDismissal: true } current)
            current._onInteraction(hwnd);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvStdcall)])]
    private static nint MouseHook(int code, nuint message, LowLevelMouse* mouse)
    {
        if (code == 0 && (mouse->Flags & MouseInjected) == 0)
            _current?.TrackMouse(message, *mouse);
        return CallNextHookEx(0, code, message, mouse);
    }

    private void TrackMouse(nuint message, LowLevelMouse mouse)
    {
        if (TrackDismissal && message is WmLeftButtonDown or WmRightButtonDown or WmMiddleButtonDown or WmXButtonDown)
            _onInteraction(WindowFromPoint(mouse.Point));

        if (!TrackSelection)
        {
            _pressed = _previousClick = false;
            return;
        }

        switch (message)
        {
            case WmLeftButtonDown:
                KillTimer(_hwnd, SelectionTimer);
                _target = 0;
                _pressed = true;
                _dragged = false;
                _down = mouse.Point;
                _doubleClick = _previousClick && unchecked(mouse.Time - _previousClickTime) <= GetDoubleClickTime()
                    && Math.Abs(_down.X - _previousDown.X) * 2 <= GetSystemMetrics(SmCxDoubleClk)
                    && Math.Abs(_down.Y - _previousDown.Y) * 2 <= GetSystemMetrics(SmCyDoubleClk);
                _previousClickTime = mouse.Time;
                _previousDown = _down;
                break;

            case WmMouseMove when _pressed:
                _dragged |= IsDrag(mouse.Point);
                break;

            case WmLeftButtonUp when _pressed:
                _pressed = false;
                _dragged |= IsDrag(mouse.Point);
                _previousClick = !_dragged && !_doubleClick;
                if (_dragged || _doubleClick)
                {
                    _target = GetForegroundWindow();
                    _released = mouse.Point;
                    _probeAfter = Environment.TickCount64 + 80;
                    SetTimer(_hwnd, SelectionTimer, 80, 0);
                }
                break;
        }
    }

    private bool IsDrag(Point position)
    {
        long dx = (long)position.X - _down.X, dy = (long)position.Y - _down.Y;
        return Math.Abs(dx) > 12 || Math.Abs(dy) > 12 || dx * dx + dy * dy > 144;
    }

    public void Dispose()
    {
        _lifetime.Cancel();
        try { _thread.Dispose(); }
        finally { _lifetime.Dispose(); }
    }
}
