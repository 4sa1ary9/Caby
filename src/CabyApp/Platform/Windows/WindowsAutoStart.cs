using System.ComponentModel;
using static CabyApp.Platform.Windows.Win32Native;

namespace CabyApp.Platform.Windows;

internal static unsafe class WindowsAutoStart
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "Caby";
    private const int ErrorMoreData = 234;

    internal static bool IsEnabled()
    {
        int error = RegOpenKeyEx(HkeyCurrentUser, RunKey, 0, KeyQueryValue, out nint key);
        if (error == ErrorFileNotFound)
            return false;
        ThrowOnError(error);
        try
        {
            string command = GetCommand();
            Span<char> buffer = stackalloc char[command.Length + 1];
            uint bytes = (uint)(buffer.Length * sizeof(char));
            uint type;
            fixed (char* data = buffer)
                error = RegQueryValueEx(key, ValueName, 0, out type, (byte*)data, ref bytes);
            if (error is ErrorFileNotFound or ErrorMoreData)
                return false;
            ThrowOnError(error);
            if (type != RegSz || (bytes & 1) != 0)
                return false;
            return buffer[..(int)(bytes / sizeof(char))].TrimEnd('\0').Equals(command, StringComparison.OrdinalIgnoreCase);
        }
        finally { RegCloseKey(key); }
    }

    internal static void SetEnabled(bool enabled)
    {
        string? command = enabled ? GetCommand() : null;
        int error = enabled
            ? RegCreateKeyEx(HkeyCurrentUser, RunKey, 0, 0, 0, KeySetValue, 0, out nint key, 0)
            : RegOpenKeyEx(HkeyCurrentUser, RunKey, 0, KeySetValue, out key);
        if (!enabled && error == ErrorFileNotFound)
            return;
        ThrowOnError(error);
        try
        {
            if (command is null)
            {
                error = RegDeleteValue(key, ValueName);
                if (error != ErrorFileNotFound)
                    ThrowOnError(error);
                return;
            }

            fixed (char* data = command)
                ThrowOnError(RegSetValueEx(key, ValueName, 0, RegSz, data, (uint)((command.Length + 1) * sizeof(char))));
        }
        finally { RegCloseKey(key); }
    }

    private static string GetCommand() =>
        $"\"{Environment.ProcessPath ?? throw new InvalidOperationException("无法获取 Caby 可执行文件路径。")}\"";

    private static void ThrowOnError(int error)
    {
        if (error != 0)
            throw new Win32Exception(error);
    }
}
