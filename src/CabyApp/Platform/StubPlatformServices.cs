using CabyCore.Domain;
using CabyCore.Models;

namespace CabyApp.Platform;

public sealed class StubPlatformServices : IPlatformServices
{
    private const string WindowsOnly = "当前系统仅支持界面预览。请在 Windows 上使用此功能。";

    public PlatformCapabilities Capabilities { get; } = new(false, false, false, false, false);
    public event Action<HotKeyAction>? HotKeyPressed { add { } remove { } }
    public event Action<PointD, SourceSnapshot>? SelectionBubbleRequested { add { } remove { } }

    public string? SetHotKey(HotKeyAction action, HotKeySpec key) => key.IsEmpty ? null : WindowsOnly;
    public string? SetSelectionBubbleEnabled(bool enabled) => enabled ? WindowsOnly : null;
    public Task<SelectionCaptureResult> CaptureSelectionAsync(bool includeContext, CancellationToken ct = default) =>
        ct.IsCancellationRequested
            ? Task.FromCanceled<SelectionCaptureResult>(ct)
            : Task.FromResult(new SelectionCaptureResult(null, Error: WindowsOnly));
    public CapturedBitmap CaptureScreenRegion(RectD physicalRect) => throw new PlatformNotSupportedException(WindowsOnly);
    public Task<OcrCaptureResult> RecognizeTextAsync(CapturedBitmap bitmap, CancellationToken ct = default) =>
        ct.IsCancellationRequested
            ? Task.FromCanceled<OcrCaptureResult>(ct)
            : Task.FromResult(new OcrCaptureResult(null, Error: WindowsOnly));

    public PointD GetCursorPosition() => default;
    public RectD GetVirtualScreenBounds() => default;
    public MonitorWorkArea GetMonitorWorkArea(PointD physicalPoint) => new(default, default, 1);
    public void ConfigureFloatingWindow(nint hwnd, bool acceptsInput, bool darkMode, bool topmost = true, bool mica = false) { }
    public bool SetWindowInputMode(nint hwnd, bool acceptsInput) => false;
    public void SetWindowDismissal(nint hwnd, Action? dismiss) { }
    public bool IsAutoStartEnabled() => false;
    public void SetAutoStartEnabled(bool enabled)
    {
        if (enabled)
            throw new PlatformNotSupportedException(WindowsOnly);
    }

    public string GetOcrStatus() => WindowsOnly;
    public bool OpenWindowsOcrSettings() => false;
    public void Dispose() { }
}
