using CabyCore.Domain;
using CabyCore.Models;

namespace CabyApp.Platform;

public enum HotKeyAction { ExplainSelection, ManualInput, ScreenshotOcr }

public sealed record SelectionCaptureResult(
    SourceSnapshot? Snapshot, PromptContext? Context = null, string? ContextSummary = null, string? Error = null);

public sealed record OcrCaptureResult(string? Text, string? Error = null, string? Warning = null);

public sealed class CapturedBitmap : IDisposable
{
    private byte[]? _pixels;

    public CapturedBitmap(int width, int height, byte[] pixels)
    {
        ArgumentNullException.ThrowIfNull(pixels);
        if (width <= 0 || height <= 0 || (long)width * height != pixels.Length / 4L || pixels.Length % 4 != 0)
            throw new ArgumentException("像素缓冲区尺寸与 BGRA32 位图不匹配。", nameof(pixels));

        Width = width;
        Height = height;
        _pixels = pixels;
    }

    public int Width { get; }
    public int Height { get; }
    public int Stride => checked(Width * 4);
    public ReadOnlyMemory<byte> Pixels =>
        Volatile.Read(ref _pixels) ?? throw new ObjectDisposedException(nameof(CapturedBitmap));

    public void Dispose() => Interlocked.Exchange(ref _pixels, null);
}

public sealed record PlatformCapabilities(
    bool GlobalHotKeys, bool SelectionCapture, bool SelectionBubble, bool ScreenshotOcr, bool AutoStart);

public readonly record struct MonitorWorkArea(RectD PhysicalBounds, RectD DipBounds, double Scale)
{
    public RectD PlaceFloatingWindow(PointD physicalAnchor, double widthDip, double heightDip)
    {
        double width = Math.Clamp(widthDip, 0, DipBounds.Width) * Scale;
        double height = Math.Clamp(heightDip, 0, DipBounds.Height * 0.8) * Scale;
        return new RectD(
            Math.Clamp(physicalAnchor.X, PhysicalBounds.X, Math.Max(PhysicalBounds.X, PhysicalBounds.Right - width)),
            Math.Clamp(physicalAnchor.Y, PhysicalBounds.Y, Math.Max(PhysicalBounds.Y, PhysicalBounds.Bottom - height)),
            width, height);
    }
}

public interface IPlatformServices : IDisposable
{
    PlatformCapabilities Capabilities { get; }

    // Windows 通知来自后台线程，更新 Avalonia 控件前需切换至 UI 线程。
    event Action<HotKeyAction>? HotKeyPressed;
    event Action<PointD, SourceSnapshot>? SelectionBubbleRequested;

    string? SetHotKey(HotKeyAction action, HotKeySpec key);
    string? SetSelectionBubbleEnabled(bool enabled);
    Task<SelectionCaptureResult> CaptureSelectionAsync(bool includeContext, CancellationToken ct = default);
    CapturedBitmap CaptureScreenRegion(RectD physicalRect);
    Task<OcrCaptureResult> RecognizeTextAsync(CapturedBitmap bitmap, CancellationToken ct = default);

    PointD GetCursorPosition();
    RectD GetVirtualScreenBounds();
    MonitorWorkArea GetMonitorWorkArea(PointD physicalPoint);
    void ConfigureFloatingWindow(nint hwnd, bool acceptsInput, bool darkMode, bool topmost = true, bool mica = false);
    bool SetWindowInputMode(nint hwnd, bool acceptsInput);
    // 浮窗被其他窗口取代为前景或收到外部点击时，在 UI 线程调用 dismiss。传入 null 停止观察。
    void SetWindowDismissal(nint hwnd, Action? dismiss);
    bool IsAutoStartEnabled();
    void SetAutoStartEnabled(bool enabled);
    string GetOcrStatus();
    bool OpenWindowsOcrSettings();
}
