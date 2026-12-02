using CabyCore.Domain;
using CabyCore.Models;
using static CabyApp.Platform.Windows.Win32Native;

namespace CabyApp.Platform.Windows;

internal static unsafe class WindowsSelectionCapture
{
    private const int TextPatternId = 10014;
    private const int ValuePatternId = 10002;
    private static readonly Guid AutomationClass = new("FF48DBA4-60EF-4201-AA87-54103EEF594E");
    private static readonly Guid AutomationInterface = new("30CBE57D-D9D0-452A-AB13-7AC5AC4825EE");
    private static readonly Guid TextPatternInterface = new("32EBA289-3583-42C9-9C59-3B6D9A1E9B6A");
    private static readonly Guid ValuePatternInterface = new("A94CD8B1-0844-4CD6-9D2D-640537AB39E9");

    internal static SelectionCaptureResult Capture(bool includeContext, CancellationToken ct, nint expectedForeground = 0)
    {
        ct.ThrowIfCancellationRequested();
        var hwnd = GetForegroundWindow();
        if (hwnd == 0 || expectedForeground != 0 && hwnd != expectedForeground ||
            GetWindowThreadProcessId(hwnd, out var pid) == 0 || pid == (uint)Environment.ProcessId)
            return Failed("来源窗口已经切换或不可用。");

        var uia = ReadUia(includeContext, ct);
        if (uia.IsPassword)
            return Failed("当前控件受密码保护。");
        if (GetForegroundWindow() != hwnd)
            return Failed("来源窗口已经切换。");

        var text = uia.Text;
        var kind = CaptureSourceKind.Uia;
        if (text is not { Length: > 0 })
        {
            var copied = WindowsClipboardCapture.Capture(hwnd, ct);
            if (copied.Error is { } error)
                return Failed(error);
            text = copied.Text;
            kind = CaptureSourceKind.Clipboard;
        }
        if (text is not { Length: > 0 })
            return Failed("没有读到选中的文本。");

        var snapshot = WithSource(text, kind, uia.Bounds, hwnd, pid);
        var context = includeContext
            ? ContextExtractor.Extract(uia.Document ?? "", text, snapshot.WindowTitle)
            : default;
        return new SelectionCaptureResult(snapshot, context.Item1, context.Item2);
    }

    internal static SourceSnapshot? Probe(nint expectedForeground, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        if (expectedForeground == 0 || GetForegroundWindow() != expectedForeground ||
            GetWindowThreadProcessId(expectedForeground, out var pid) == 0 || pid == (uint)Environment.ProcessId)
            return null;

        var uia = ReadUia(false, ct);
        return uia.Text is { Length: > 0 } && GetForegroundWindow() == expectedForeground
            ? WithSource(uia.Text, CaptureSourceKind.Uia, uia.Bounds, expectedForeground, pid)
            : null;
    }

    private static SelectionCaptureResult Failed(string message) => new(null, Error: message + "请改用手动输入。");

    private static SourceSnapshot WithSource(string text, CaptureSourceKind kind, RectD? bounds, nint hwnd, uint pid) =>
        new(text, kind)
        {
            ProcessId = unchecked((int)pid),
            ProcessName = ReadProcessName(pid),
            WindowTitle = ReadWindowTitle(hwnd),
            SelectionBounds = bounds
        };

    private static string? ReadWindowTitle(nint hwnd)
    {
        var length = GetWindowTextLength(hwnd);
        if (length <= 0)
            return null;
        var buffer = new char[length + 1];
        fixed (char* chars = buffer)
        {
            var copied = GetWindowText(hwnd, chars, buffer.Length);
            return copied > 0 ? new string(chars, 0, copied) : null;
        }
    }

    private static string? ReadProcessName(uint pid)
    {
        var process = OpenProcess(ProcessQueryLimitedInformation, 0, pid);
        if (process == 0)
            return null;
        try
        {
            var buffer = new char[32768];
            var length = (uint)buffer.Length;
            fixed (char* chars = buffer)
                return QueryFullProcessImageName(process, 0, chars, ref length) != 0
                    ? Path.GetFileName(new string(chars, 0, (int)length)) : null;
        }
        finally
        {
            CloseHandle(process);
        }
    }

    private readonly record struct UiaSelection(string? Text, RectD? Bounds, string? Document, bool IsPassword = false);

    private static UiaSelection ReadUia(bool includeContext, CancellationToken ct)
    {
        var hr = CoInitializeEx(0, CoinitMultithreaded);
        if (hr < 0 && hr != RpcEChangedMode)
            return default;

        nint automation = 0, element = 0, pattern = 0, ranges = 0, range = 0, document = 0;
        try
        {
            if (CoCreateInstance(AutomationClass, 0, ClsctxInprocServer, AutomationInterface, out automation) < 0 ||
                automation == 0)
                return default;

            // IUIAutomation::GetFocusedElement
            element = GetReference(automation, 8);
            if (element == 0)
                return default;
            int password = 0;
            var getIsPassword = (delegate* unmanaged[Stdcall]<nint, int*, int>)Slot(element, 35);
            if (getIsPassword(element, &password) >= 0 && password != 0)
                return new(null, null, null, IsPassword: true);

            ct.ThrowIfCancellationRequested();
            pattern = GetPattern(element, TextPatternId, TextPatternInterface);
            string? selected = null;
            RectD? bounds = null;
            string? documentText = null;
            if (pattern != 0)
            {
                // IUIAutomationTextPattern::GetSelection
                ranges = GetReference(pattern, 5);
                if (ranges != 0)
                {
                    int count = 0;
                    var getLength = (delegate* unmanaged[Stdcall]<nint, int*, int>)Slot(ranges, 3);
                    var getElement = (delegate* unmanaged[Stdcall]<nint, int, nint*, int>)Slot(ranges, 4);
                    // Disjoint ranges have no single verbatim selection. Let the editor combine them via copy.
                    if (getLength(ranges, &count) >= 0 && count == 1 &&
                        getElement(ranges, 0, &range) >= 0 && range != 0)
                    {
                        selected = ReadText(range);
                        if (selected is { Length: > 0 })
                            bounds = ReadBounds(range);
                    }
                }

                if (includeContext)
                {
                    ct.ThrowIfCancellationRequested();
                    // IUIAutomationTextPattern::get_DocumentRange
                    document = GetReference(pattern, 7);
                    if (document != 0)
                        documentText = ReadText(document);
                }
            }

            if (includeContext && string.IsNullOrEmpty(documentText))
            {
                ct.ThrowIfCancellationRequested();
                documentText = ReadValue(element);
            }
            ct.ThrowIfCancellationRequested();
            return new(selected, bounds, documentText);
        }
        finally
        {
            Release(document);
            Release(range);
            Release(ranges);
            Release(pattern);
            Release(element);
            Release(automation);
            if (hr >= 0)
                CoUninitialize();
        }
    }

    private static nint GetPattern(nint element, int id, Guid iid)
    {
        nint unknown = 0, pattern = 0;
        try
        {
            var getCurrentPattern = (delegate* unmanaged[Stdcall]<nint, int, nint*, int>)Slot(element, 16);
            if (getCurrentPattern(element, id, &unknown) < 0 || unknown == 0)
                return 0;
            var queryInterface = (delegate* unmanaged[Stdcall]<nint, Guid*, nint*, int>)Slot(unknown, 0);
            if (queryInterface(unknown, &iid, &pattern) >= 0)
                return pattern;
            Release(pattern);
            return 0;
        }
        finally
        {
            Release(unknown);
        }
    }

    private static string? ReadText(nint range)
    {
        nint value = 0;
        try
        {
            var getText = (delegate* unmanaged[Stdcall]<nint, int, nint*, int>)Slot(range, 12);
            return getText(range, -1, &value) >= 0 ? ReadBstr(value) : null;
        }
        finally
        {
            SysFreeString(value);
        }
    }

    private static string? ReadValue(nint element)
    {
        var pattern = GetPattern(element, ValuePatternId, ValuePatternInterface);
        if (pattern == 0)
            return null;
        nint value = 0;
        try
        {
            var getCurrentValue = (delegate* unmanaged[Stdcall]<nint, nint*, int>)Slot(pattern, 4);
            return getCurrentValue(pattern, &value) >= 0 ? ReadBstr(value) : null;
        }
        finally
        {
            SysFreeString(value);
            Release(pattern);
        }
    }

    private static RectD? ReadBounds(nint range)
    {
        nint array = 0;
        try
        {
            var getBoundingRectangles = (delegate* unmanaged[Stdcall]<nint, nint*, int>)Slot(range, 10);
            if (getBoundingRectangles(range, &array) < 0 || array == 0 || SafeArrayGetDim(array) != 1 ||
                SafeArrayGetLBound(array, 1, out var lower) < 0 || SafeArrayGetUBound(array, 1, out var upper) < 0)
                return null;
            var count = (long)upper - lower + 1;
            if (count < 4 || count > int.MaxValue || count % 4 != 0 ||
                SafeArrayAccessData(array, out var data) < 0)
                return null;
            try
            {
                if (data == 0)
                    return null;
                var values = new ReadOnlySpan<double>((void*)data, (int)count);
                RectD? bounds = null;
                for (var i = 0; i < values.Length; i += 4)
                {
                    var rect = new RectD(values[i], values[i + 1], values[i + 2], values[i + 3]);
                    if (rect.Width <= 0 || rect.Height <= 0 || !double.IsFinite(rect.X) || !double.IsFinite(rect.Y) ||
                        !double.IsFinite(rect.Right) || !double.IsFinite(rect.Bottom))
                        continue;
                    if (bounds is { } current)
                    {
                        var x = Math.Min(current.X, rect.X);
                        var y = Math.Min(current.Y, rect.Y);
                        rect = new RectD(x, y, Math.Max(current.Right, rect.Right) - x,
                            Math.Max(current.Bottom, rect.Bottom) - y);
                    }
                    bounds = rect;
                }
                return bounds;
            }
            finally
            {
                SafeArrayUnaccessData(array);
            }
        }
        finally
        {
            if (array != 0)
                SafeArrayDestroy(array);
        }
    }

    private static string? ReadBstr(nint pointer) =>
        pointer == 0 ? null : new string((char*)pointer, 0, checked((int)SysStringLen(pointer)));

    private static nint GetReference(nint pointer, int slot)
    {
        nint result = 0;
        if (((delegate* unmanaged[Stdcall]<nint, nint*, int>)Slot(pointer, slot))(pointer, &result) >= 0)
            return result;
        Release(result);
        return 0;
    }

    private static nint Slot(nint pointer, int slot) => (*(nint**)pointer)[slot];

    private static void Release(nint pointer)
    {
        if (pointer != 0)
            ((delegate* unmanaged[Stdcall]<nint, uint>)Slot(pointer, 2))(pointer);
    }
}
