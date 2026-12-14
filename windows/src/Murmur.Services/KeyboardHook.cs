using System.Diagnostics;
using System.Runtime.InteropServices;
using Murmur.Core;

namespace Murmur.Services;

/// <summary>
/// Watches the dictation key (<see cref="Hotkey"/>) system-wide through a low-level keyboard hook.
/// The key itself is always swallowed, so it does nothing else while Murmur runs. Space and other
/// keys are only reported while it is held, so normal typing is untouched.
/// </summary>
/// <remarks>
/// The hook runs on its own thread and only decides what to swallow; the handler must hand real work
/// to another thread. Every key on the whole pc waits for the hook to answer, so with the hook on the
/// ui thread, starting the mic there stalled all typing (and windows drops a hook that answers too
/// slowly too often).
/// </remarks>
public sealed partial class KeyboardHook : IDisposable
{
    public enum KeyEvent
    {
        HotkeyDown,
        HotkeyUp,
        Space,
        OtherKey,
    }

    /// <summary>
    /// Called on the hook's thread, which every key on the pc waits for: decide, never block.
    /// Returns <c>true</c> to swallow the key (so e.g. the locking space is never typed).
    /// </summary>
    public delegate bool Handler(KeyEvent keyEvent, TimeSpan time);

    private const string Category = "hotkey";
    private const int LowLevelKeyboardHook = 13;
    private const nint KeyDownMessage = 0x0100;
    private const nint KeyUpMessage = 0x0101;
    private const nint SystemKeyDownMessage = 0x0104;
    private const nint SystemKeyUpMessage = 0x0105;
    private const uint QuitMessage = 0x0012;
    private const uint KeepMessage = 0;
    private const uint InjectedFlag = 0x10;
    // altgr arrives as a made-up left ctrl with this scan code, then right alt
    private const uint AltGrControlScanCode = 0x21D;
    private const nint Swallow = 1;

    private readonly Handler _handler;
    // kept in a field: the hook only holds a raw pointer, the gc must not collect the delegate
    private readonly HookProc _callback;
    private readonly AccessibilityShortcuts _accessibilityShortcuts = new();
    // guards everything below that the hook thread and the ui thread both touch
    private readonly Lock _gate = new();
    private Thread? _thread;
    private uint _threadId;
    private volatile bool _isActive;
    private Hotkey _hotkey = Hotkey.Default;
    private bool _isHotkeyDown;
    private bool _isSwallowingSpace;
    private (HotkeyRecorder Recorder, Action<HotkeyRecording> Completion)? _recording;

    public KeyboardHook(Handler handler)
    {
        _handler = handler;
        _callback = Callback;
    }

    public bool IsActive => _isActive;

    /// <summary>The key to watch. Changing it forgets a press in progress.</summary>
    public Hotkey Hotkey
    {
        get
        {
            lock (_gate)
            {
                return _hotkey;
            }
        }
        set
        {
            lock (_gate)
            {
                _hotkey = value;
                _isHotkeyDown = false;
                _isSwallowingSpace = false;
            }
            KeepCapsLockOff(value);
            if (value.IsShift)
            {
                _accessibilityShortcuts.TurnOff();
            }
            else
            {
                _accessibilityShortcuts.Restore();
            }
        }
    }

    /// <summary>Installs the hook on its own thread. Returns <c>false</c> when Windows refused it (logged).</summary>
    public bool Start()
    {
        if (IsActive)
        {
            return true;
        }
        KeepCapsLockOff(Hotkey);
        using var installed = new ManualResetEventSlim();
        _thread = new Thread(() => Run(installed)) { IsBackground = true, Name = "keyboard hook" };
        _thread.Start();
        installed.Wait();
        return IsActive;
    }

    /// <summary>
    /// Catches the next single key (every key is swallowed meanwhile, dictation is paused) and
    /// reports it from inside the hook, on its thread, once it's decided: do the work elsewhere.
    /// A recording already running is cancelled.
    /// </summary>
    public void Record(Action<HotkeyRecording> completion)
    {
        CancelRecording();
        lock (_gate)
        {
            _isHotkeyDown = false;
            _isSwallowingSpace = false;
            _recording = (new HotkeyRecorder(), completion);
        }
    }

    public void CancelRecording()
    {
        Action<HotkeyRecording>? completion;
        lock (_gate)
        {
            completion = _recording?.Completion;
            _recording = null;
        }
        completion?.Invoke(HotkeyRecording.Cancelled);
    }

    public void Dispose()
    {
        if (_thread is { } thread)
        {
            // the thread unhooks once its message loop ends
            NativeMethods.PostThreadMessageW(_threadId, QuitMessage, 0, 0);
            thread.Join();
            _thread = null;
        }
        _accessibilityShortcuts.Restore();
    }

    // the hook thread: windows calls the hook from inside GetMessage, so the loop must keep running
    private void Run(ManualResetEventSlim installed)
    {
        _threadId = NativeMethods.GetCurrentThreadId();
        // makes sure the thread has a message queue before Dispose can post the quit to it
        NativeMethods.PeekMessageW(out _, 0, 0, 0, KeepMessage);
        var hook = NativeMethods.SetWindowsHookExW(
            LowLevelKeyboardHook,
            Marshal.GetFunctionPointerForDelegate(_callback),
            NativeMethods.GetModuleHandleW(null),
            0);
        if (hook == 0)
        {
            Log.Error(Category, $"installing the keyboard hook failed with win32 error {Marshal.GetLastPInvokeError()}");
            installed.Set();
            return;
        }
        _isActive = true;
        Log.Info(Category, "keyboard hook installed on its own thread");
        installed.Set();
        while (NativeMethods.GetMessageW(out _, 0, 0, 0) > 0)
        {
            // nothing to dispatch: the thread has no windows, the hook runs inside GetMessage
        }
        _isActive = false;
        NativeMethods.UnhookWindowsHookEx(hook);
    }

    private nint Callback(int code, nint message, nint data)
    {
        if (code >= 0)
        {
            var info = Marshal.PtrToStructure<KeyInfo>(data);
            // our own ctrl+v and other tools' synthetic keys pass straight through
            var isInjected = (info.Flags & InjectedFlag) != 0;
            if (!isInjected && Handle(info, message))
            {
                return Swallow;
            }
        }
        return NativeMethods.CallNextHookEx(0, code, message, data);
    }

    private bool Handle(KeyInfo info, nint message)
    {
        lock (_gate)
        {
            return Decide(info, message);
        }
    }

    private bool Decide(KeyInfo info, nint message)
    {
        var isDown = message is KeyDownMessage or SystemKeyDownMessage;
        var isUp = message is KeyUpMessage or SystemKeyUpMessage;
        var key = info.VirtualKey;
        if (key == VirtualKeys.LeftControl && info.ScanCode == AltGrControlScanCode)
        {
            // altgr's ctrl half: belongs to right alt, so it goes wherever right alt goes
            return _recording is not null || _hotkey.VirtualKey == VirtualKeys.RightAlt;
        }
        if (_recording is not null)
        {
            Record(key, isDown, isUp);
            return true;
        }
        var time = Stopwatch.GetElapsedTime(0);
        if (key == _hotkey.VirtualKey)
        {
            // windows repeats a held key; only the first down and the final up mean anything
            if (isDown && !_isHotkeyDown)
            {
                _isHotkeyDown = true;
                _handler(KeyEvent.HotkeyDown, time);
            }
            else if (isUp && _isHotkeyDown)
            {
                _isHotkeyDown = false;
                _handler(KeyEvent.HotkeyUp, time);
                // in case caps lock got switched while the hook couldn't see it (e.g. an admin window had focus).
                // sent from another thread: a key sent from inside the hook would come back into it
                if (_hotkey == Hotkey.CapsLock)
                {
                    ThreadPool.QueueUserWorkItem(_ => SyntheticKeys.TurnOffCapsLock());
                }
            }
            return true;
        }
        if (key == VirtualKeys.Space && isDown && _isHotkeyDown)
        {
            _isSwallowingSpace = _handler(KeyEvent.Space, time);
            return _isSwallowingSpace;
        }
        if (key == VirtualKeys.Space && isUp && _isSwallowingSpace)
        {
            _isSwallowingSpace = false;
            return true;
        }
        if (isDown && _isHotkeyDown)
        {
            _handler(KeyEvent.OtherKey, time);
        }
        return false;
    }

    private void Record(uint key, bool isDown, bool isUp)
    {
        if (_recording is not { } recording)
        {
            return;
        }
        var result = isDown ? recording.Recorder.KeyDown(key)
            : isUp ? recording.Recorder.KeyUp(key)
            : HotkeyRecording.Waiting;
        if (result == HotkeyRecording.Waiting)
        {
            return;
        }
        _recording = null;
        recording.Completion(result);
    }

    // caps lock can't be switched by the user while it's the dictation key, so it must never stay on
    private static void KeepCapsLockOff(Hotkey hotkey)
    {
        if (hotkey == Hotkey.CapsLock)
        {
            SyntheticKeys.TurnOffCapsLock();
        }
    }

    private delegate nint HookProc(int code, nint message, nint data);

    [StructLayout(LayoutKind.Sequential)]
    private readonly struct KeyInfo
    {
        public readonly uint VirtualKey;
        public readonly uint ScanCode;
        public readonly uint Flags;
        public readonly uint Time;
        public readonly nint ExtraInfo;
    }

    // winuser.h's MSG: only received, never read
    [StructLayout(LayoutKind.Sequential)]
    private readonly struct Message
    {
        public readonly nint Window;
        public readonly uint Id;
        public readonly nint WParam;
        public readonly nint LParam;
        public readonly uint Time;
        public readonly int X;
        public readonly int Y;
        public readonly uint Private;
    }

    private static partial class NativeMethods
    {
        [LibraryImport("user32.dll", SetLastError = true)]
        public static partial nint SetWindowsHookExW(int hookType, nint callback, nint module, uint threadId);

        [LibraryImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static partial bool UnhookWindowsHookEx(nint hook);

        [LibraryImport("user32.dll")]
        public static partial nint CallNextHookEx(nint hook, int code, nint message, nint data);

        [LibraryImport("user32.dll")]
        public static partial int GetMessageW(out Message message, nint window, uint filterMin, uint filterMax);

        [LibraryImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static partial bool PeekMessageW(out Message message, nint window, uint filterMin, uint filterMax, uint remove);

        [LibraryImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static partial bool PostThreadMessageW(uint threadId, uint message, nint wParam, nint lParam);

        [LibraryImport("kernel32.dll")]
        public static partial uint GetCurrentThreadId();

        [LibraryImport("kernel32.dll", StringMarshalling = StringMarshalling.Utf16)]
        public static partial nint GetModuleHandleW(string? moduleName);
    }
}
