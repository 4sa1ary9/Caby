using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using static CabyApp.Platform.Windows.Win32Native;

namespace CabyApp.Platform.Windows;

[SupportedOSPlatform("windows")]
internal sealed class WindowsMessageThread : IDisposable
{
    private readonly object _gate = new();
    private readonly TaskCompletionSource<uint> _ready = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource _stopped = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly Thread _thread;
    private Action<nint>? _pending;
    private bool _disposed;

    internal WindowsMessageThread(string name, Action<nint, Message> onMessage, Action<nint> onExit)
    {
        _thread = new Thread(() => Run(onMessage, onExit)) { IsBackground = true, Name = name };
        _thread.SetApartmentState(ApartmentState.STA);
        _thread.Start();
        try { _ready.Task.GetAwaiter().GetResult(); }
        catch
        {
            _thread.Join();
            throw;
        }
    }

    internal T Invoke<T>(Func<nint, T> operation)
    {
        lock (_gate)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            var completion = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
            Volatile.Write(ref _pending, hwnd =>
            {
                try { completion.SetResult(operation(hwnd)); }
                catch (Exception error) { completion.SetException(error); }
            });
            if (PostThreadMessage(_ready.Task.Result, WmApp, 0, 0) == 0)
            {
                int error = Marshal.GetLastPInvokeError();
                Interlocked.Exchange(ref _pending, null);
                throw new Win32Exception(error);
            }

            Task.WhenAny(completion.Task, _stopped.Task).GetAwaiter().GetResult();
            if (!completion.Task.IsCompleted)
                throw new InvalidOperationException("Windows 消息线程已退出。");
            return completion.Task.GetAwaiter().GetResult();
        }
    }

    private void Run(Action<nint, Message> onMessage, Action<nint> onExit)
    {
        nint hwnd = 0;
        try
        {
            hwnd = CreateWindowEx(0, "Static", null, 0, 0, 0, 0, 0, HwndMessage, 0, GetModuleHandle(null), 0);
            if (hwnd == 0)
                throw new Win32Exception(Marshal.GetLastPInvokeError());

            _ready.SetResult(GetCurrentThreadId());
            while (true)
            {
                int status = GetMessage(out var message, 0, 0, 0);
                if (status < 0)
                    throw new Win32Exception(Marshal.GetLastPInvokeError());
                if (status == 0)
                    break;

                if (message.Id == WmApp && message.Hwnd == 0)
                    Interlocked.Exchange(ref _pending, null)?.Invoke(hwnd);
                else
                {
                    onMessage(hwnd, message);
                    DispatchMessage(in message);
                }
            }
        }
        catch (Exception error)
        {
            if (!_ready.TrySetException(error))
                System.Diagnostics.Trace.TraceError("{0}", error);
        }
        finally
        {
            try
            {
                if (hwnd != 0)
                {
                    try { onExit(hwnd); }
                    finally { DestroyWindow(hwnd); }
                }
            }
            finally { _stopped.SetResult(); }
        }
    }

    public void Dispose()
    {
        lock (_gate)
        {
            if (_disposed)
                return;
            if (!_stopped.Task.IsCompleted && PostThreadMessage(_ready.Task.Result, WmQuit, 0, 0) == 0)
            {
                int error = Marshal.GetLastPInvokeError();
                if (!_stopped.Task.IsCompleted)
                    throw new Win32Exception(error);
            }
            _thread.Join();
            _disposed = true;
        }
    }
}
