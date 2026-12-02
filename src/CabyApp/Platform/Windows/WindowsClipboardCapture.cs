using System.Diagnostics;
using System.Runtime.InteropServices;
using static CabyApp.Platform.Windows.Win32Native;

namespace CabyApp.Platform.Windows;

internal static unsafe class WindowsClipboardCapture
{
    private const int CopyTimeoutMilliseconds = 220;
    private const ushort LeftControl = 0xA2;
    private const ushort KeyC = 0x43;
    private static readonly ushort[] Modifiers = [0xA0, 0xA1, LeftControl, 0xA3, 0xA4, 0xA5, 0x5B, 0x5C];
    private static readonly SemaphoreSlim CaptureGate = new(1, 1);

    private readonly record struct ClipboardItem(uint Format, nint Handle);

    internal static (string? Text, string? Error) Capture(nint sourceWindow, CancellationToken ct)
    {
        CaptureGate.Wait(ct);
        try { return CaptureCore(sourceWindow, ct); }
        finally { CaptureGate.Release(); }
    }

    private static (string? Text, string? Error) CaptureCore(nint sourceWindow, CancellationToken ct)
    {
        if (GetForegroundWindow() != sourceWindow)
            return (null, "来源窗口已经切换。");

        var backup = new List<ClipboardItem>();
        var clipboardWindow = CreateWindowEx(0, "STATIC", null, 0, 0, 0, 0, 0, HwndMessage, 0, 0, 0);
        if (clipboardWindow == 0)
            return (null, "无法创建剪贴板窗口。");

        try
        {
            if (OpenClipboard(clipboardWindow) == 0)
                return (null, "剪贴板正被其他应用占用。");
            uint originalSequence;
            try
            {
                if (!ReadSnapshot(backup, ct))
                    return (null, "无法完整枚举当前剪贴板格式。");
                // 读取延迟呈现的格式可能增加序号。
                originalSequence = GetClipboardSequenceNumber();
            }
            finally
            {
                CloseClipboard();
            }

            ct.ThrowIfCancellationRequested();
            if (GetForegroundWindow() != sourceWindow)
                return (null, "来源窗口已经切换。");
            if (GetClipboardSequenceNumber() != originalSequence)
                return (null, "剪贴板在取词前已更新。");
            if (!SendCopy())
                return (null, "Windows 未能向来源窗口发送复制快捷键。");

            // 已发送复制键后，取消也必须等这次剪贴板恢复结束。
            var result = ReadCopiedText(clipboardWindow, originalSequence, backup);
            ct.ThrowIfCancellationRequested();
            return result;
        }
        finally
        {
            foreach (var item in backup)
                Release(item);
            DestroyWindow(clipboardWindow);
        }
    }

    private static (string?, string?) ReadCopiedText(nint window, uint originalSequence,
        List<ClipboardItem> backup)
    {
        var start = Stopwatch.GetTimestamp();
        while (Stopwatch.GetElapsedTime(start).TotalMilliseconds < CopyTimeoutMilliseconds)
        {
            var capturedSequence = GetClipboardSequenceNumber();
            if (capturedSequence != originalSequence && OpenClipboard(window) != 0)
            {
                try
                {
                    // 锁内复核，防止等待打开时覆盖后续复制。
                    if (GetClipboardSequenceNumber() != capturedSequence)
                        return (null, "剪贴板已被其他操作更新。");

                    string? text;
                    var restored = false;
                    try
                    {
                        text = ReadUnicodeText();
                    }
                    finally
                    {
                        if (GetClipboardSequenceNumber() == capturedSequence)
                            restored = RestoreSnapshot(backup);
                    }

                    if (text is { Length: > 0 })
                    {
                        if (!restored)
                            Trace.TraceWarning("无法完整恢复取词前的剪贴板内容。");
                        return (text, null);
                    }

                    return (null, restored ? "来源应用没有提供可读取的 Unicode 文本。" : "无法完整恢复取词前的剪贴板内容。");
                }
                finally
                {
                    CloseClipboard();
                }
            }

            var remaining = CopyTimeoutMilliseconds - Stopwatch.GetElapsedTime(start).TotalMilliseconds;
            if (remaining > 0)
                Thread.Sleep(Math.Min(8, (int)Math.Ceiling(remaining)));
        }

        return (null, "等待来源应用复制选区超时。");
    }

    private static bool ReadSnapshot(List<ClipboardItem> backup, CancellationToken ct)
    {
        uint format = 0;
        while ((format = EnumClipboardFormats(format)) != 0)
        {
            ct.ThrowIfCancellationRequested();
            // 私有与所有者显示格式依赖原剪贴板窗口的生命周期。
            if (format == CfOwnerDisplay || format is >= CfPrivateFirst and <= CfPrivateLast)
                continue;
            var source = GetClipboardData(format);
            if (source == 0)
                continue;
            var copy = format switch
            {
                CfEnhMetaFile or CfDisplayEnhMetaFile => CopyEnhMetaFile(source, null),
                CfBitmap or CfDisplayBitmap => OleDuplicateData(source, (ushort)CfBitmap, GmemMoveable),
                CfMetaFilePict or CfDisplayMetaFilePict => OleDuplicateData(source, (ushort)CfMetaFilePict, GmemMoveable),
                CfPalette => OleDuplicateData(source, (ushort)CfPalette, GmemMoveable),
                _ => CopyGlobalMemory(source)
            };
            if (copy == 0)
                continue;

            var item = new ClipboardItem(format, copy);
            try
            {
                backup.Add(item);
            }
            catch
            {
                Release(item);
                throw;
            }
        }
        return Marshal.GetLastPInvokeError() == 0;
    }

    private static nint CopyGlobalMemory(nint source)
    {
        var length = GlobalSize(source);
        if (length == 0)
            return 0;
        var sourceData = GlobalLock(source);
        if (sourceData == 0)
            return 0;

        nint copy = 0;
        try
        {
            copy = GlobalAlloc(GmemMoveable, length);
            if (copy == 0)
                return 0;
            var destination = GlobalLock(copy);
            if (destination == 0)
                return 0;
            try
            {
                NativeMemory.Copy((void*)sourceData, (void*)destination, length);
            }
            finally
            {
                GlobalUnlock(copy);
            }

            var result = copy;
            copy = 0;
            return result;
        }
        finally
        {
            GlobalUnlock(source);
            if (copy != 0)
                GlobalFree(copy);
        }
    }

    private static string? ReadUnicodeText()
    {
        var handle = GetClipboardData(CfUnicodeText);
        if (handle == 0)
            return null;
        var length = GlobalSize(handle) / sizeof(char);
        if (length == 0 || length > int.MaxValue)
            return null;
        var data = GlobalLock(handle);
        if (data == 0)
            return null;
        try
        {
            var chars = new ReadOnlySpan<char>((void*)data, (int)length);
            var terminator = chars.IndexOf('\0');
            return terminator >= 0 ? new string(chars[..terminator]) : null;
        }
        finally
        {
            GlobalUnlock(handle);
        }
    }

    private static bool RestoreSnapshot(List<ClipboardItem> backup)
    {
        if (EmptyClipboard() == 0)
            return false;

        var restored = true;
        for (var i = 0; i < backup.Count; i++)
        {
            var item = backup[i];
            if (SetClipboardData(item.Format, item.Handle) != 0)
                backup[i] = item with { Handle = 0 }; // 句柄所有权已转给系统。
            else
                restored = false;
        }
        return restored;
    }

    private static void Release(ClipboardItem item)
    {
        if (item.Handle == 0)
            return;
        switch (item.Format)
        {
            case CfBitmap or CfDisplayBitmap or CfPalette:
                DeleteObject(item.Handle);
                break;
            case CfEnhMetaFile or CfDisplayEnhMetaFile:
                DeleteEnhMetaFile(item.Handle);
                break;
            case CfMetaFilePict or CfDisplayMetaFilePict:
                var data = GlobalLock(item.Handle);
                if (data != 0)
                {
                    try { DeleteMetaFile(((MetaFilePict*)data)->MetaFile); }
                    finally { GlobalUnlock(item.Handle); }
                }
                GlobalFree(item.Handle);
                break;
            default:
                GlobalFree(item.Handle);
                break;
        }
    }

    private static bool SendCopy()
    {
        var inputs = stackalloc Input[Modifiers.Length + 4];
        var count = 0;
        foreach (var key in Modifiers)
        {
            if (GetAsyncKeyState(key) < 0)
                inputs[count++] = Key(key, KeyUp | (key is 0xA3 or 0xA5 or 0x5B or 0x5C ? KeyExtended : 0));
        }

        inputs[count++] = Key(LeftControl, 0);
        inputs[count++] = Key(KeyC, 0);
        inputs[count++] = Key(KeyC, KeyUp);
        inputs[count++] = Key(LeftControl, KeyUp);

        var sent = SendInput((uint)count, inputs, sizeof(Input));
        if (sent == count)
            return true;
        if (sent > count - 4)
        {
            inputs[0] = Key(KeyC, KeyUp);
            inputs[1] = Key(LeftControl, KeyUp);
            SendInput(2, inputs, sizeof(Input));
        }
        // 即使只送达按下 C 的事件，应用也可能已经执行复制。
        return sent >= count - 2;
    }

    private static Input Key(ushort key, uint flags) => new()
    {
        Type = InputKeyboard,
        Data = new InputData { Keyboard = new KeyboardInput { VirtualKey = key, Flags = flags } }
    };
}
