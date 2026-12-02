using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using CabyCore.Domain;
using static CabyApp.Platform.Windows.Win32Native;

namespace CabyApp.Platform.Windows;

[SupportedOSPlatform("windows")]
internal sealed class WindowsHotKeyService : IDisposable
{
    private readonly Dictionary<HotKeyAction, (int Id, HotKeySpec Key)> _registered = [];
    private readonly WindowsMessageThread _thread;

    internal WindowsHotKeyService(Action<HotKeyAction> onPressed)
    {
        _thread = new("Caby 全局热键", (hwnd, message) =>
        {
            if (message.Id != WmHotKey)
                return;
            foreach (var (action, registration) in _registered)
            {
                if ((nuint)registration.Id == message.WParam)
                {
                    _ = Task.Run(() => onPressed(action));
                    break;
                }
            }
        }, hwnd =>
        {
            foreach (var registration in _registered.Values)
                UnregisterHotKey(hwnd, registration.Id);
            _registered.Clear();
        });
    }

    internal string? SetHotKey(HotKeyAction action, HotKeySpec key)
    {
        if (!Enum.IsDefined(action))
            throw new ArgumentOutOfRangeException(nameof(action));
        return _thread.Invoke(hwnd => SetHotKey(hwnd, action, key));
    }

    private string? SetHotKey(nint hwnd, HotKeyAction action, HotKeySpec key)
    {
        bool hadPrevious = _registered.TryGetValue(action, out var previous);
        if (key == previous.Key)
            return null;

        foreach (var (other, registration) in _registered)
        {
            if (other != action && key.ConflictsWith(registration.Key))
                return $"快捷键 {key} 已分配给 Caby 的其他操作。";
        }

        // Register the replacement first so a conflict leaves the previous key active.
        int baseId = 1 + (int)action * 2;
        int newId = previous.Id == baseId ? baseId + 1 : baseId;
        if (!key.IsEmpty && RegisterHotKey(hwnd, newId, key.Modifiers | ModNoRepeat, key.VirtualKey) == 0)
        {
            int error = Marshal.GetLastPInvokeError();
            return error == ErrorHotKeyAlreadyRegistered
                ? $"快捷键 {key} 已被系统或其他应用占用。"
                : $"无法注册快捷键 {key}（{new Win32Exception(error).Message}）。";
        }

        if (hadPrevious && UnregisterHotKey(hwnd, previous.Id) == 0)
        {
            int error = Marshal.GetLastPInvokeError();
            if (!key.IsEmpty)
                UnregisterHotKey(hwnd, newId);
            return $"无法释放旧快捷键 {previous.Key}（{new Win32Exception(error).Message}）。";
        }

        if (key.IsEmpty)
            _registered.Remove(action);
        else
            _registered[action] = (newId, key);
        return null;
    }

    public void Dispose() => _thread.Dispose();
}
