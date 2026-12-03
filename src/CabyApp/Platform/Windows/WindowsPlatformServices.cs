using System.Collections.Concurrent;
using System.ComponentModel;
using System.Runtime.Versioning;
using Avalonia.Threading;
using CabyCore.Domain;
using CabyCore.Models;

namespace CabyApp.Platform.Windows;

[SupportedOSPlatform("windows")]
public sealed class WindowsPlatformServices : IPlatformServices
{
    private readonly object _gate = new();
    private readonly ConcurrentDictionary<nint, Action> _windowDismissals = new();
    private WindowsHotKeyService? _hotKeys;
    private WindowsInteractionMonitor? _interaction;
    private volatile bool _selectionBubbleEnabled;
    private bool _disposed;

    public PlatformCapabilities Capabilities { get; } = new(true, true, true, true, true);
    public event Action<HotKeyAction>? HotKeyPressed;
    public event Action<PointD, SourceSnapshot>? SelectionBubbleRequested;

    public string? SetHotKey(HotKeyAction action, HotKeySpec key)
    {
        lock (_gate)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (_hotKeys is null && key.IsEmpty)
                return null;
            try
            {
                _hotKeys ??= new WindowsHotKeyService(NotifyHotKey);
                return _hotKeys.SetHotKey(action, key);
            }
            catch (Win32Exception error) { return $"无法设置全局快捷键（{error.Message}）。"; }
        }
    }

    public string? SetSelectionBubbleEnabled(bool enabled)
    {
        lock (_gate)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            try
            {
                if (enabled)
                    _interaction ??= new WindowsInteractionMonitor(ProbeSelection, DismissOutsideWindows);
                _selectionBubbleEnabled = enabled;
                if (_interaction is not null)
                    _interaction.TrackSelection = enabled;
                StopUnusedInteractionMonitor();
            }
            catch (Win32Exception error) { return $"无法{(enabled ? "安装" : "移除")}划词鼠标钩子（{error.Message}）。"; }
            return null;
        }
    }

    public Task<SelectionCaptureResult> CaptureSelectionAsync(bool includeContext, CancellationToken ct = default)
    {
        ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
        nint target = Win32Native.GetForegroundWindow();
        if (target == 0)
            return Task.FromResult(new SelectionCaptureResult(null, Error: "找不到前景窗口。请选中文字后重试，或使用手动输入。"));
        return Task.Run(() => WindowsSelectionCapture.Capture(includeContext, ct, target), ct);
    }

    public CapturedBitmap CaptureScreenRegion(RectD physicalRect) => WindowsScreenshotOcr.CaptureScreenRegion(physicalRect);

    public Task<OcrCaptureResult> RecognizeTextAsync(CapturedBitmap bitmap, CancellationToken ct = default) =>
        WindowsScreenshotOcr.RecognizeTextAsync(bitmap, ct);

    public PointD GetCursorPosition() => WindowsWindowInterop.GetCursorPosition();
    public RectD GetVirtualScreenBounds() => WindowsWindowInterop.GetVirtualScreenBounds();
    public MonitorWorkArea GetMonitorWorkArea(PointD physicalPoint) => WindowsWindowInterop.GetMonitorWorkArea(physicalPoint);

    public void ConfigureFloatingWindow(nint hwnd, bool acceptsInput, bool darkMode, bool topmost = true, bool mica = false) =>
        WindowsWindowInterop.ConfigureFloatingWindow(hwnd, acceptsInput, darkMode, topmost, mica);

    public bool SetWindowInputMode(nint hwnd, bool acceptsInput) => WindowsWindowInterop.SetWindowInputMode(hwnd, acceptsInput);

    public void SetWindowDismissal(nint hwnd, Action? dismiss)
    {
        lock (_gate)
        {
            if (_disposed || hwnd == 0)
                return;
            try
            {
                if (dismiss is null)
                    _windowDismissals.TryRemove(hwnd, out _);
                else
                {
                    _interaction ??= new WindowsInteractionMonitor(ProbeSelection, DismissOutsideWindows);
                    _windowDismissals[hwnd] = dismiss;
                }
                if (_interaction is not null)
                    _interaction.TrackDismissal = !_windowDismissals.IsEmpty;
                StopUnusedInteractionMonitor();
            }
            catch (Win32Exception error) { System.Diagnostics.Trace.TraceError("无法观察浮窗外部操作。{0}", error); }
        }
    }

    private void StopUnusedInteractionMonitor()
    {
        if (_selectionBubbleEnabled || !_windowDismissals.IsEmpty || _interaction is null)
            return;
        _interaction.Dispose();
        _interaction = null;
    }

    private void DismissOutsideWindows(nint target)
    {
        nint owner = Win32Native.GetAncestor(target, Win32Native.GaRootOwner);
        foreach (var (window, dismiss) in _windowDismissals)
        {
            if (target == window || owner == window)
                continue;
            Dispatcher.UIThread.Post(() =>
            {
                if (_windowDismissals.TryGetValue(window, out var current) && ReferenceEquals(current, dismiss))
                    dismiss();
            });
        }
    }

    public bool IsAutoStartEnabled() => WindowsAutoStart.IsEnabled();
    public void SetAutoStartEnabled(bool enabled) => WindowsAutoStart.SetEnabled(enabled);
    public string GetOcrStatus() => WindowsScreenshotOcr.GetStatus();
    public bool OpenWindowsOcrSettings() =>
        Win32Native.ShellExecute(0, "open", "ms-settings:regionlanguage", null, null, 1) > 32;

    private void NotifyHotKey(HotKeyAction action)
    {
        if (!Volatile.Read(ref _disposed))
            HotKeyPressed?.Invoke(action);
    }

    private void ProbeSelection(PointD point, nint target, CancellationToken ct)
    {
        var requested = SelectionBubbleRequested;
        if (!_selectionBubbleEnabled || requested is null)
            return;

        var snapshot = WindowsSelectionCapture.Probe(target, ct);
        if (_selectionBubbleEnabled && snapshot is not null && !ct.IsCancellationRequested && Win32Native.GetForegroundWindow() == target)
            requested(point, snapshot);
    }

    public void Dispose()
    {
        lock (_gate)
        {
            if (_disposed)
                return;
            Volatile.Write(ref _disposed, true);
            _windowDismissals.Clear();
            try { _interaction?.Dispose(); }
            finally { _hotKeys?.Dispose(); }
        }
    }
}
