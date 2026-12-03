using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Text;
using CabyCore.Models;
using static CabyApp.Platform.Windows.Win32Native;

namespace CabyApp.Platform.Windows;

[SupportedOSPlatform("windows")]
internal static unsafe class WindowsScreenshotOcr
{
    private const string LanguageSettings = "请前往 Windows 设置 → 时间和语言 → 语言和区域，安装所需语言的 OCR 功能，或改用手动输入。";
    private const int WinRtBgra8 = 87;
    private const int WinRtIgnoreAlpha = 2;
    private static readonly Guid OcrEngineStatics = new("5BFFA85A-3384-3540-9940-699120D428A8");
    private static readonly Guid BufferFactory = new("71AF914D-C10F-484B-BC50-14BC623B3A27");
    private static readonly Guid BufferByteAccess = new("905A0FEF-BC53-11DF-8C49-001E4FC686DA");
    private static readonly Guid SoftwareBitmapStatics = new("DF0385DB-672F-4A9D-806E-C2442F343E86");
    private static readonly Guid AsyncInfo = new("00000036-0000-0000-C000-000000000046");

    [StructLayout(LayoutKind.Sequential)]
    private struct WordBounds
    {
        public float X;
        public float Y;
        public float Width;
        public float Height;
    }

    public static CapturedBitmap CaptureScreenRegion(RectD physicalRect)
    {
        var screen = WindowsWindowInterop.GetVirtualScreenBounds();
        var left = Math.Max(screen.X, Math.Floor(physicalRect.X));
        var top = Math.Max(screen.Y, Math.Floor(physicalRect.Y));
        var right = Math.Min(screen.Right, Math.Ceiling(physicalRect.Right));
        var bottom = Math.Min(screen.Bottom, Math.Ceiling(physicalRect.Bottom));
        if (!double.IsFinite(physicalRect.Width) || !double.IsFinite(physicalRect.Height) ||
            physicalRect.Width <= 0 || physicalRect.Height <= 0 ||
            !double.IsFinite(left) || !double.IsFinite(top) || !double.IsFinite(right) || !double.IsFinite(bottom) ||
            left >= right || top >= bottom)
            throw new ArgumentOutOfRangeException(nameof(physicalRect), "截图区域为空或超出屏幕范围。");

        int width = checked((int)(right - left));
        int height = checked((int)(bottom - top));
        var pixels = new byte[checked(width * height * 4)];
        // 等待刚关闭的选区遮罩从桌面合成画面移除。
        DwmFlush();
        var screenDc = GetDC(0);
        if (screenDc == 0)
            throw new InvalidOperationException("无法读取屏幕内容。");

        nint memoryDc = 0;
        nint bitmap = 0;
        try
        {
            memoryDc = CreateCompatibleDC(screenDc);
            bitmap = CreateCompatibleBitmap(screenDc, width, height);
            if (memoryDc == 0 || bitmap == 0)
                throw new InvalidOperationException("无法创建截图位图。");

            var previous = SelectObject(memoryDc, bitmap);
            if (previous == 0 || previous == -1)
                throw new InvalidOperationException("无法准备截图位图。");
            if (BitBlt(memoryDc, 0, 0, width, height, screenDc, (int)left, (int)top, Srccopy) == 0)
                throw new InvalidOperationException("无法截取屏幕选区。");

            // GetDIBits requires the bitmap to be deselected from the memory DC.
            var removed = SelectObject(memoryDc, previous);
            if (removed == 0 || removed == -1)
                throw new InvalidOperationException("无法读取截图位图。");

            var info = new BitmapInfo
            {
                Header = new BitmapInfoHeader
                {
                    Size = (uint)sizeof(BitmapInfoHeader), Width = width, Height = -height,
                    Planes = 1, BitCount = 32, Compression = BiRgb
                }
            };
            fixed (byte* destination = pixels)
                if (GetDIBits(screenDc, bitmap, 0, (uint)height, destination, &info, DibRgbColors) != height)
                    throw new InvalidOperationException("无法读取完整的截图像素。");
        }
        finally
        {
            if (memoryDc != 0)
                DeleteDC(memoryDc);
            if (bitmap != 0)
                DeleteObject(bitmap);
            ReleaseDC(0, screenDc);
        }

        // BI_RGB leaves the fourth byte undefined. Expose opaque BGRA to callers.
        for (int offset = 3; offset < pixels.Length; offset += 4)
            pixels[offset] = byte.MaxValue;
        return new CapturedBitmap(width, height, pixels);
    }

    public static Task<OcrCaptureResult> RecognizeTextAsync(CapturedBitmap bitmap, CancellationToken ct) =>
        Task.Run(() => RecognizeText(bitmap, ct), ct);

    internal static string GetStatus()
    {
        try
        {
            int hr = RoInitialize(RoInitMultithreaded);
            if (hr != RpcEChangedMode)
                Check(hr);
            try
            {
                using var factory = GetFactory("Windows.Media.Ocr.OcrEngine", OcrEngineStatics);
                using var engine = ReadInterface(factory.Value, 10);
                return engine.Value != 0 ? "系统 OCR 可用。" : $"Windows 未找到与当前语言匹配的 OCR 语言包。{LanguageSettings}";
            }
            finally
            {
                if (hr >= 0)
                    RoUninitialize();
            }
        }
        catch (Exception error) when (error is COMException or DllNotFoundException or EntryPointNotFoundException)
        {
            return OcrUnavailable(error);
        }
    }

    private static OcrCaptureResult RecognizeText(CapturedBitmap bitmap, CancellationToken ct)
    {
        try
        {
            var hr = RoInitialize(RoInitMultithreaded);
            if (hr != RpcEChangedMode)
                Check(hr);
            try
            {
                using var factory = GetFactory("Windows.Media.Ocr.OcrEngine", OcrEngineStatics);
                // IOcrEngineStatics: MaxImageDimension at slot 6; TryCreateFromUserProfileLanguages at 10.
                using var engine = ReadInterface(factory.Value, 10);
                if (engine.Value == 0)
                    return new(null, $"Windows 未找到与当前语言匹配的 OCR 语言包。{LanguageSettings}");

                uint maximum = 0;
                Check(((delegate* unmanaged[Stdcall]<nint, uint*, int>)Slot(factory.Value, 6))(factory.Value, &maximum));
                if (bitmap.Width > maximum || bitmap.Height > maximum)
                    return new(null, $"截图宽高需各在 {maximum} 像素以内。请缩小截图范围或改用手动输入。");

                ct.ThrowIfCancellationRequested();
                using var image = CreateSoftwareBitmap(bitmap);
                return ReadOcrResult(engine.Value, image.Value, (long)bitmap.Width * bitmap.Height, ct);
            }
            finally
            {
                if (hr >= 0)
                    RoUninitialize();
            }
        }
        catch (Exception error) when (error is COMException or DllNotFoundException or EntryPointNotFoundException)
        {
            return new(null, OcrUnavailable(error));
        }
    }

    private static string OcrUnavailable(Exception error) => error.HResult == unchecked((int)0x80073D54)
        ? "此 Windows 环境要求 Caby 具有 MSIX 包标识才能使用系统 OCR。请改用手动输入。"
        : $"Windows OCR 无法运行（0x{error.HResult:X8}）。{LanguageSettings}";

    private static ComReference CreateSoftwareBitmap(CapturedBitmap bitmap)
    {
        ReadOnlySpan<byte> pixels = bitmap.Pixels.Span;
        using var bufferFactory = GetFactory("Windows.Storage.Streams.Buffer", BufferFactory);
        nint bufferValue = 0;
        var hr = ((delegate* unmanaged[Stdcall]<nint, uint, nint*, int>)Slot(bufferFactory.Value, 6))
            (bufferFactory.Value, (uint)pixels.Length, &bufferValue);
        using var buffer = OwnResult(hr, bufferValue);
        using var bytes = QueryInterface(buffer.Value, BufferByteAccess);
        byte* destination = null;
        // IBufferByteAccess inherits IUnknown, so Buffer is slot 3.
        Check(((delegate* unmanaged[Stdcall]<nint, byte**, int>)Slot(bytes.Value, 3))(bytes.Value, &destination));
        if (destination == null)
            throw new COMException("Windows Runtime 未返回像素缓冲区。", unchecked((int)0x80004003));
        pixels.CopyTo(new Span<byte>(destination, pixels.Length));
        Check(((delegate* unmanaged[Stdcall]<nint, uint, int>)Slot(buffer.Value, 8))(buffer.Value, (uint)pixels.Length));

        using var imageFactory = GetFactory("Windows.Graphics.Imaging.SoftwareBitmap", SoftwareBitmapStatics);
        nint image = 0;
        // ISoftwareBitmapStatics.CreateCopyWithAlphaFromBuffer makes the image independent of IBuffer.
        hr = ((delegate* unmanaged[Stdcall]<nint, nint, int, int, int, int, nint*, int>)Slot(imageFactory.Value, 10))
            (imageFactory.Value, buffer.Value, WinRtBgra8, bitmap.Width, bitmap.Height, WinRtIgnoreAlpha, &image);
        return OwnResult(hr, image);
    }

    private static OcrCaptureResult ReadOcrResult(nint engine, nint image, long imageArea, CancellationToken ct)
    {
        nint operationValue = 0;
        var hr = ((delegate* unmanaged[Stdcall]<nint, nint, nint*, int>)Slot(engine, 6))(engine, image, &operationValue);
        using var operation = OwnResult(hr, operationValue);
        using var asyncInfo = QueryInterface(operation.Value, AsyncInfo);
        const int started = 0;
        const int completed = 1;
        const int canceled = 2;
        int status = started;
        try
        {
            // Keep the MTA and its native references on the same worker through completion.
            do
            {
                ct.ThrowIfCancellationRequested();
                Check(((delegate* unmanaged[Stdcall]<nint, int*, int>)Slot(asyncInfo.Value, 7))(asyncInfo.Value, &status));
                if (status == started)
                    Thread.Sleep(12);
            } while (status == started);

            ct.ThrowIfCancellationRequested();
            if (status == canceled)
                return new(null, "Windows 已取消 OCR 识别。请重新截图或改用手动输入。");
            if (status != completed)
            {
                int error = 0;
                Check(((delegate* unmanaged[Stdcall]<nint, int*, int>)Slot(asyncInfo.Value, 8))(asyncInfo.Value, &error));
                Check(error);
                return new(null, $"Windows OCR 识别失败。{LanguageSettings}");
            }

            // IAsyncOperation<T>.GetResults is slot 8 after the two Completed accessors.
            using var result = ReadInterface(operation.Value, 8);
            return RebuildText(result.Value, imageArea, ct);
        }
        finally
        {
            if (status == started)
                ((delegate* unmanaged[Stdcall]<nint, int>)Slot(asyncInfo.Value, 9))(asyncInfo.Value);
            else
                ((delegate* unmanaged[Stdcall]<nint, int>)Slot(asyncInfo.Value, 10))(asyncInfo.Value);
        }
    }

    private static OcrCaptureResult RebuildText(nint result, long imageArea, CancellationToken ct)
    {
        using var lines = ReadInterface(result, 6);
        uint lineCount = VectorSize(lines.Value);
        var recognized = new List<(string Text, float Left)>();
        double asciiWidth = 0;
        int asciiCharacters = 0;
        double wordHeight = 0;
        int boxes = 0;
        for (uint i = 0; i < lineCount; i++)
        {
            ct.ThrowIfCancellationRequested();
            using var line = VectorItem(lines.Value, i);
            var text = ReadString(line.Value, 7);
            if (string.IsNullOrWhiteSpace(text))
                continue;

            float left = float.PositiveInfinity;
            using var words = ReadInterface(line.Value, 6);
            uint wordCount = VectorSize(words.Value);
            for (uint j = 0; j < wordCount; j++)
            {
                using var word = VectorItem(words.Value, j);
                WordBounds bounds = default;
                Check(((delegate* unmanaged[Stdcall]<nint, WordBounds*, int>)Slot(word.Value, 6))(word.Value, &bounds));
                if (!float.IsFinite(bounds.X) || !float.IsFinite(bounds.Width) || !float.IsFinite(bounds.Height) ||
                    bounds.Width <= 0 || bounds.Height <= 0)
                    continue;

                left = Math.Min(left, bounds.X);
                wordHeight += bounds.Height;
                boxes++;
                var wordText = ReadString(word.Value, 7);
                if (wordText.Length > 0 && wordText.All(char.IsAscii))
                {
                    asciiWidth += bounds.Width;
                    asciiCharacters += wordText.Length;
                }
            }
            recognized.Add((text, left));
        }

        if (recognized.Count == 0)
            return new(null, "截图中未识别到文字。请放大文字后重新截图，或改用手动输入。");

        double margin = recognized.Min(line => line.Left);
        double charWidth = asciiCharacters > 0 ? asciiWidth / asciiCharacters : wordHeight / Math.Max(boxes, 1) * 0.55;
        var output = new StringBuilder();
        foreach (var line in recognized)
        {
            if (output.Length > 0)
                output.Append('\n');
            if (double.IsFinite(line.Left) && charWidth > 0)
                output.Append(' ', (int)Math.Clamp(Math.Round((line.Left - margin) / charWidth), 0, 120));
            output.Append(line.Text);
        }

        var finalText = output.ToString();
        int glyphs = finalText.Count(c => !char.IsWhiteSpace(c));
        // WinRT exposes no confidence score; flag sparse or visibly garbled results for review.
        bool lowQuality = (glyphs < 4 && imageArea >= 50_000) ||
            finalText.Count(c => c == '\uFFFD' || (char.IsControl(c) && !char.IsWhiteSpace(c))) > glyphs / 4;
        return new(finalText, Warning: lowQuality ? "识别到的文字可能不完整，请核对代码或重新截图。" : null);
    }

    // Windows SDK WinRT interfaces start after the six IInspectable slots.
    private static nint Slot(nint instance, int index) => instance != 0
        ? (*(nint**)instance)[index]
        : throw new COMException("Windows Runtime 未返回接口。", unchecked((int)0x80004003));

    private static ComReference GetFactory(string runtimeClass, Guid iid)
    {
        HStringHeader header = default;
        nint classId = 0;
        fixed (char* name = runtimeClass)
        {
            // This is a fast-pass HSTRING. It borrows the fixed text and stack header only for this call.
            Check(WindowsCreateStringReference(name, (uint)runtimeClass.Length, &header, &classId));
            nint factory = 0;
            var hr = RoGetActivationFactory(classId, &iid, &factory);
            return OwnResult(hr, factory);
        }
    }

    private static ComReference QueryInterface(nint instance, Guid iid)
    {
        nint value = 0;
        var hr = ((delegate* unmanaged[Stdcall]<nint, Guid*, nint*, int>)Slot(instance, 0))(instance, &iid, &value);
        return OwnResult(hr, value);
    }

    private static ComReference ReadInterface(nint instance, int slot)
    {
        nint value = 0;
        var hr = ((delegate* unmanaged[Stdcall]<nint, nint*, int>)Slot(instance, slot))(instance, &value);
        return OwnResult(hr, value);
    }

    private static uint VectorSize(nint instance)
    {
        uint size = 0;
        Check(((delegate* unmanaged[Stdcall]<nint, uint*, int>)Slot(instance, 7))(instance, &size));
        return size;
    }

    private static ComReference VectorItem(nint instance, uint index)
    {
        nint value = 0;
        var hr = ((delegate* unmanaged[Stdcall]<nint, uint, nint*, int>)Slot(instance, 6))(instance, index, &value);
        return OwnResult(hr, value);
    }

    private static string ReadString(nint instance, int slot)
    {
        nint value = 0;
        try
        {
            Check(((delegate* unmanaged[Stdcall]<nint, nint*, int>)Slot(instance, slot))(instance, &value));
            uint length = 0;
            var text = WindowsGetStringRawBuffer(value, &length);
            return length == 0 ? "" : new string(text, 0, checked((int)length));
        }
        finally
        {
            if (value != 0)
                WindowsDeleteString(value);
        }
    }

    private static void Check(int hr)
    {
        if (hr < 0)
            throw new COMException("Windows Runtime 调用失败。", hr);
    }

    private static ComReference OwnResult(int hr, nint value)
    {
        var reference = new ComReference(value);
        if (hr < 0)
            reference.Dispose();
        Check(hr);
        return reference;
    }

    private readonly struct ComReference(nint value) : IDisposable
    {
        public nint Value { get; } = value;

        public void Dispose()
        {
            if (Value != 0)
                ((delegate* unmanaged[Stdcall]<nint, uint>)Slot(Value, 2))(Value);
        }
    }
}
