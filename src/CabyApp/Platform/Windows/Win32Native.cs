using System.Runtime.InteropServices;

namespace CabyApp.Platform.Windows;

internal static unsafe partial class Win32Native
{
    internal static readonly nint HwndMessage = -3;
    internal const uint WmHotKey = 0x0312;
    internal const uint WmQuit = 0x0012;
    internal const uint WmTimer = 0x0113;
    internal const uint WmApp = 0x8000;
    internal const uint WmLeftButtonDown = 0x0201;
    internal const uint WmLeftButtonUp = 0x0202;
    internal const uint WmRightButtonDown = 0x0204;
    internal const uint WmMiddleButtonDown = 0x0207;
    internal const uint WmXButtonDown = 0x020B;
    internal const uint WmMouseMove = 0x0200;
    internal const uint EventSystemForeground = 3;
    internal const uint GaRootOwner = 3;
    internal const int WhMouseLl = 14;
    internal const uint MouseInjected = 1;
    internal const uint ModNoRepeat = 0x4000;
    internal const int ErrorHotKeyAlreadyRegistered = 1409;
    internal const int GwlExStyle = -20;
    internal const int WsExNoActivate = 0x08000000;
    internal const int WsExToolWindow = 0x80;
    internal const int SwpNoSize = 0x0001;
    internal const int SwpNoMove = 0x0002;
    internal const int SwpNoZOrder = 0x0004;
    internal const int SwpNoActivate = 0x0010;
    internal const int SwpFrameChanged = 0x0020;
    internal const int DwmUseImmersiveDarkMode = 20;
    internal const int DwmWindowCornerPreference = 33;
    internal const int DwmRound = 2;
    internal const int DwmSystemBackdropType = 38;
    internal const int DwmMainWindowBackdrop = 2;
    internal const uint MonitorDefaultToNearest = 2;
    internal const int SmCxDoubleClk = 36;
    internal const int SmCyDoubleClk = 37;
    internal const int SmXVirtualScreen = 76;
    internal const int SmYVirtualScreen = 77;
    internal const int SmCxVirtualScreen = 78;
    internal const int SmCyVirtualScreen = 79;
    internal static readonly nint HkeyCurrentUser = unchecked((int)0x80000001);
    internal const int KeyQueryValue = 0x0001;
    internal const int KeySetValue = 0x0002;
    internal const int RegSz = 1;
    internal const int ErrorFileNotFound = 2;
    internal const int RpcEChangedMode = unchecked((int)0x80010106);

    [StructLayout(LayoutKind.Sequential)]
    internal struct Point(int x, int y)
    {
        internal int X = x;
        internal int Y = y;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct Rect
    {
        internal int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct Message
    {
        internal nint Hwnd;
        internal uint Id;
        internal nuint WParam;
        internal nint LParam;
        internal uint Time;
        internal Point Cursor;
        internal uint Private;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct LowLevelMouse
    {
        internal Point Point;
        internal uint MouseData, Flags, Time;
        internal nuint ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct MonitorInfo
    {
        internal uint Size;
        internal Rect Monitor, Work;
        internal uint Flags;
    }

    [LibraryImport("kernel32.dll", EntryPoint = "GetModuleHandleW", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
    internal static partial nint GetModuleHandle(string? module);

    [LibraryImport("kernel32.dll")]
    internal static partial uint GetCurrentThreadId();

    [LibraryImport("user32.dll", EntryPoint = "CreateWindowExW", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
    internal static partial nint CreateWindowEx(uint exStyle, string className, string? title, uint style,
        int x, int y, int width, int height, nint parent, nint menu, nint instance, nint parameter);

    [LibraryImport("user32.dll", SetLastError = true)]
    internal static partial int DestroyWindow(nint hwnd);

    [LibraryImport("user32.dll", EntryPoint = "GetMessageW", SetLastError = true)]
    internal static partial int GetMessage(out Message message, nint hwnd, uint minimum, uint maximum);

    [LibraryImport("user32.dll", EntryPoint = "DispatchMessageW")]
    internal static partial nint DispatchMessage(in Message message);

    [LibraryImport("user32.dll", EntryPoint = "PostThreadMessageW", SetLastError = true)]
    internal static partial int PostThreadMessage(uint threadId, uint message, nuint wParam, nint lParam);

    [LibraryImport("user32.dll", SetLastError = true)]
    internal static partial int RegisterHotKey(nint hwnd, int id, uint modifiers, uint virtualKey);

    [LibraryImport("user32.dll", SetLastError = true)]
    internal static partial int UnregisterHotKey(nint hwnd, int id);

    [LibraryImport("user32.dll", EntryPoint = "SetWindowsHookExW", SetLastError = true)]
    internal static partial nint SetWindowsHookEx(
        int type, delegate* unmanaged[Stdcall]<int, nuint, LowLevelMouse*, nint> callback, nint module, uint threadId);

    [LibraryImport("user32.dll", SetLastError = true)]
    internal static partial int UnhookWindowsHookEx(nint hook);

    [LibraryImport("user32.dll")]
    internal static partial nint CallNextHookEx(nint hook, int code, nuint wParam, LowLevelMouse* lParam);

    [LibraryImport("user32.dll", SetLastError = true)]
    internal static partial nint SetWinEventHook(uint first, uint last, nint module,
        delegate* unmanaged[Stdcall]<nint, uint, nint, int, int, uint, uint, void> callback,
        uint process, uint thread, uint flags);

    [LibraryImport("user32.dll")]
    internal static partial int UnhookWinEvent(nint hook);

    [LibraryImport("user32.dll")]
    internal static partial nint WindowFromPoint(Point point);

    [LibraryImport("user32.dll")]
    internal static partial nint GetAncestor(nint hwnd, uint flags);

    [LibraryImport("user32.dll")]
    internal static partial uint GetDoubleClickTime();

    [LibraryImport("user32.dll")]
    internal static partial nuint SetTimer(nint hwnd, nuint id, uint interval, nint callback);

    [LibraryImport("user32.dll")]
    internal static partial int KillTimer(nint hwnd, nuint id);

    // GWL_EXSTYLE holds a 32-bit DWORD on both 32-bit and 64-bit Windows.
    [LibraryImport("user32.dll", EntryPoint = "GetWindowLongW", SetLastError = true)]
    internal static partial int GetWindowLong(nint hwnd, int index);

    [LibraryImport("user32.dll", EntryPoint = "SetWindowLongW", SetLastError = true)]
    internal static partial int SetWindowLong(nint hwnd, int index, int value);

    [LibraryImport("user32.dll", SetLastError = true)]
    internal static partial int SetWindowPos(nint hwnd, nint insertAfter, int x, int y, int width, int height, uint flags);

    [LibraryImport("user32.dll")]
    internal static partial int SetForegroundWindow(nint hwnd);

    [LibraryImport("user32.dll", SetLastError = true)]
    internal static partial int GetCursorPos(out Point point);

    [LibraryImport("user32.dll")]
    internal static partial int GetSystemMetrics(int index);

    [LibraryImport("user32.dll")]
    internal static partial nint MonitorFromPoint(Point point, uint flags);

    [LibraryImport("user32.dll", EntryPoint = "GetMonitorInfoW", SetLastError = true)]
    internal static partial int GetMonitorInfo(nint monitor, ref MonitorInfo info);

    [LibraryImport("shcore.dll")]
    internal static partial int GetDpiForMonitor(nint monitor, int type, out uint dpiX, out uint dpiY);

    [LibraryImport("dwmapi.dll")]
    internal static partial int DwmSetWindowAttribute(nint hwnd, int attribute, in int value, uint size);

    [LibraryImport("dwmapi.dll")]
    internal static partial int DwmFlush();

    [LibraryImport("advapi32.dll", EntryPoint = "RegOpenKeyExW", StringMarshalling = StringMarshalling.Utf16)]
    internal static partial int RegOpenKeyEx(nint key, string subKey, uint options, int access, out nint result);

    [LibraryImport("advapi32.dll", EntryPoint = "RegCreateKeyExW", StringMarshalling = StringMarshalling.Utf16)]
    internal static partial int RegCreateKeyEx(nint key, string subKey, uint reserved, nint keyClass, uint options,
        int access, nint security, out nint result, nint disposition);

    [LibraryImport("advapi32.dll", EntryPoint = "RegQueryValueExW", StringMarshalling = StringMarshalling.Utf16)]
    internal static partial int RegQueryValueEx(nint key, string valueName, nint reserved, out uint type, byte* data, ref uint size);

    [LibraryImport("advapi32.dll", EntryPoint = "RegSetValueExW", StringMarshalling = StringMarshalling.Utf16)]
    internal static partial int RegSetValueEx(nint key, string valueName, uint reserved, uint type, char* data, uint size);

    [LibraryImport("advapi32.dll", EntryPoint = "RegDeleteValueW", StringMarshalling = StringMarshalling.Utf16)]
    internal static partial int RegDeleteValue(nint key, string valueName);

    [LibraryImport("advapi32.dll")]
    internal static partial int RegCloseKey(nint key);

    [LibraryImport("shell32.dll", EntryPoint = "ShellExecuteW", StringMarshalling = StringMarshalling.Utf16)]
    internal static partial nint ShellExecute(nint owner, string verb, string file, string? parameters, string? directory, int show);

    internal const uint ProcessQueryLimitedInformation = 0x1000;
    internal const uint ClsctxInprocServer = 1;
    internal const uint CoinitMultithreaded = 0;
    internal const uint GmemMoveable = 2;
    internal const uint CfBitmap = 2;
    internal const uint CfMetaFilePict = 3;
    internal const uint CfPalette = 9;
    internal const uint CfUnicodeText = 13;
    internal const uint CfEnhMetaFile = 14;
    internal const uint CfOwnerDisplay = 0x80;
    internal const uint CfDisplayBitmap = 0x82;
    internal const uint CfDisplayMetaFilePict = 0x83;
    internal const uint CfDisplayEnhMetaFile = 0x8E;
    internal const uint CfPrivateFirst = 0x0200;
    internal const uint CfPrivateLast = 0x02FF;
    internal const uint InputKeyboard = 1;
    internal const uint KeyExtended = 1;
    internal const uint KeyUp = 2;

    [StructLayout(LayoutKind.Sequential)]
    internal struct KeyboardInput
    {
        internal ushort VirtualKey, Scan;
        internal uint Flags, Time;
        internal nuint ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct MouseInput
    {
        internal int X, Y;
        internal uint Data, Flags, Time;
        internal nuint ExtraInfo;
    }

    [StructLayout(LayoutKind.Explicit)]
    internal struct InputData
    {
        [FieldOffset(0)] internal KeyboardInput Keyboard;
        [FieldOffset(0)] internal MouseInput Mouse;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct Input
    {
        internal uint Type;
        internal InputData Data;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct MetaFilePict
    {
        internal int MappingMode, XExtent, YExtent;
        internal nint MetaFile;
    }

    [LibraryImport("user32.dll")]
    internal static partial nint GetForegroundWindow();

    [LibraryImport("user32.dll")]
    internal static partial uint GetWindowThreadProcessId(nint hwnd, out uint processId);

    [LibraryImport("user32.dll", EntryPoint = "GetWindowTextLengthW")]
    internal static partial int GetWindowTextLength(nint hwnd);

    [LibraryImport("user32.dll", EntryPoint = "GetWindowTextW")]
    internal static partial int GetWindowText(nint hwnd, char* text, int capacity);

    [LibraryImport("user32.dll", SetLastError = true)]
    internal static partial int OpenClipboard(nint hwnd);

    [LibraryImport("user32.dll")]
    internal static partial int CloseClipboard();

    [LibraryImport("user32.dll")]
    internal static partial int EmptyClipboard();

    [LibraryImport("user32.dll")]
    internal static partial uint GetClipboardSequenceNumber();

    [LibraryImport("user32.dll", SetLastError = true)]
    internal static partial uint EnumClipboardFormats(uint previous);

    [LibraryImport("user32.dll")]
    internal static partial nint GetClipboardData(uint format);

    [LibraryImport("user32.dll")]
    internal static partial nint SetClipboardData(uint format, nint data);

    [LibraryImport("user32.dll")]
    internal static partial short GetAsyncKeyState(int key);

    [LibraryImport("user32.dll", SetLastError = true)]
    internal static partial uint SendInput(uint count, Input* inputs, int size);

    [LibraryImport("kernel32.dll")]
    internal static partial nint OpenProcess(uint access, int inherit, uint processId);

    [LibraryImport("kernel32.dll")]
    internal static partial int CloseHandle(nint handle);

    [LibraryImport("kernel32.dll", EntryPoint = "QueryFullProcessImageNameW")]
    internal static partial int QueryFullProcessImageName(nint process, uint flags, char* path, ref uint size);

    [LibraryImport("kernel32.dll")]
    internal static partial nint GlobalAlloc(uint flags, nuint length);

    [LibraryImport("kernel32.dll")]
    internal static partial nint GlobalLock(nint handle);

    [LibraryImport("kernel32.dll")]
    internal static partial int GlobalUnlock(nint handle);

    [LibraryImport("kernel32.dll")]
    internal static partial nuint GlobalSize(nint handle);

    [LibraryImport("kernel32.dll")]
    internal static partial nint GlobalFree(nint handle);

    [LibraryImport("ole32.dll")]
    internal static partial int CoInitializeEx(nint reserved, uint mode);

    [LibraryImport("ole32.dll")]
    internal static partial void CoUninitialize();

    [LibraryImport("ole32.dll")]
    internal static partial int CoCreateInstance(in Guid clsid, nint outer, uint context, in Guid iid, out nint instance);

    [LibraryImport("ole32.dll")]
    internal static partial nint OleDuplicateData(nint handle, ushort format, uint flags);

    [LibraryImport("oleaut32.dll")]
    internal static partial uint SysStringLen(nint value);

    [LibraryImport("oleaut32.dll")]
    internal static partial void SysFreeString(nint value);

    [LibraryImport("oleaut32.dll")]
    internal static partial uint SafeArrayGetDim(nint array);

    [LibraryImport("oleaut32.dll")]
    internal static partial int SafeArrayGetLBound(nint array, uint dimension, out int lower);

    [LibraryImport("oleaut32.dll")]
    internal static partial int SafeArrayGetUBound(nint array, uint dimension, out int upper);

    [LibraryImport("oleaut32.dll")]
    internal static partial int SafeArrayAccessData(nint array, out nint data);

    [LibraryImport("oleaut32.dll")]
    internal static partial int SafeArrayUnaccessData(nint array);

    [LibraryImport("oleaut32.dll")]
    internal static partial int SafeArrayDestroy(nint array);

    [LibraryImport("gdi32.dll", EntryPoint = "CopyEnhMetaFileW")]
    internal static partial nint CopyEnhMetaFile(nint handle, char* fileName);

    [LibraryImport("gdi32.dll")]
    internal static partial int DeleteEnhMetaFile(nint handle);

    [LibraryImport("gdi32.dll")]
    internal static partial int DeleteMetaFile(nint handle);

    internal const uint Srccopy = 0x00CC0020;
    internal const uint DibRgbColors = 0;
    internal const uint BiRgb = 0;
    internal const uint RoInitMultithreaded = 1;

    [StructLayout(LayoutKind.Sequential)]
    internal struct BitmapInfoHeader
    {
        public uint Size;
        public int Width;
        public int Height;
        public ushort Planes;
        public ushort BitCount;
        public uint Compression;
        public uint SizeImage;
        public int XPelsPerMeter;
        public int YPelsPerMeter;
        public uint ColorsUsed;
        public uint ColorsImportant;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct BitmapInfo
    {
        public BitmapInfoHeader Header;
        public uint Color;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct HStringHeader
    {
        private fixed byte reserved[16];
        private nint alignment;
    }

    [LibraryImport("user32.dll")]
    internal static partial nint GetDC(nint window);

    [LibraryImport("user32.dll")]
    internal static partial int ReleaseDC(nint window, nint dc);

    [LibraryImport("gdi32.dll")]
    internal static partial nint CreateCompatibleDC(nint dc);

    [LibraryImport("gdi32.dll")]
    internal static partial int DeleteDC(nint dc);

    [LibraryImport("gdi32.dll")]
    internal static partial nint CreateCompatibleBitmap(nint dc, int width, int height);

    [LibraryImport("gdi32.dll")]
    internal static partial nint SelectObject(nint dc, nint obj);

    [LibraryImport("gdi32.dll")]
    internal static partial int DeleteObject(nint obj);

    [LibraryImport("gdi32.dll")]
    internal static partial int BitBlt(nint destination, int x, int y, int width, int height,
        nint source, int sourceX, int sourceY, uint operation);

    [LibraryImport("gdi32.dll")]
    internal static partial int GetDIBits(nint dc, nint bitmap, uint firstLine, uint lineCount,
        byte* pixels, BitmapInfo* info, uint colorUse);

    [LibraryImport("combase.dll")]
    internal static partial int RoInitialize(uint initType);

    [LibraryImport("combase.dll")]
    internal static partial void RoUninitialize();

    [LibraryImport("combase.dll")]
    internal static partial int RoGetActivationFactory(nint classId, Guid* iid, nint* factory);

    [LibraryImport("api-ms-win-core-winrt-string-l1-1-0.dll")]
    internal static partial int WindowsCreateStringReference(char* source, uint length, HStringHeader* header, nint* value);

    [LibraryImport("api-ms-win-core-winrt-string-l1-1-0.dll")]
    internal static partial char* WindowsGetStringRawBuffer(nint value, uint* length);

    [LibraryImport("api-ms-win-core-winrt-string-l1-1-0.dll")]
    internal static partial int WindowsDeleteString(nint value);
}
