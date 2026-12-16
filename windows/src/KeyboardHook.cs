using System;
using System.Runtime.InteropServices;
using System.Threading;

namespace HotPaste
{
    /// <summary>
    /// Low-level keyboard hook on its own thread. Windows waits for the hook before delivering every
    /// key press in the system and silently removes hooks that are too slow, so it must never wait
    /// for the UI thread (which may be busy copying a large clipboard). Triggers are posted to the UI.
    /// </summary>
    internal sealed class KeyboardHook : IDisposable
    {
        private const uint MsgReplayCapsLock = Native.WM_APP + 1;

        public readonly HotkeyStateMachine Machine = new HotkeyStateMachine();
        private readonly Action<int> onTrigger;
        private readonly SynchronizationContext ui;
        private readonly Thread thread;
        private readonly ManualResetEventSlim ready = new ManualResetEventSlim();
        private Native.LowLevelKeyboardProc proc; // kept in a field: the GC must not collect the delegate
        private IntPtr hook;
        private uint threadId;

        public bool Installed { get; private set; }

        /// <param name="onTrigger">Runs on the UI thread with the slot index.</param>
        public KeyboardHook(Action<int> onTrigger)
        {
            this.onTrigger = onTrigger;
            ui = SynchronizationContext.Current ?? new SynchronizationContext();
            thread = new Thread(Run) { IsBackground = true, Name = "HotPaste hook", Priority = ThreadPriority.AboveNormal };
            thread.Start();
            ready.Wait();
        }

        private void Run()
        {
            threadId = Native.GetCurrentThreadId();
            proc = HookProc;
            hook = Native.SetWindowsHookEx(Native.WH_KEYBOARD_LL, proc, Native.GetModuleHandle(null), 0);
            Installed = hook != IntPtr.Zero;
            if (!Installed) Log.Write("SetWindowsHookEx failed: " + Marshal.GetLastWin32Error());
            ready.Set();

            Native.MSG msg;
            while (Native.GetMessage(out msg, IntPtr.Zero, 0, 0) > 0)
            {
                if (msg.message == MsgReplayCapsLock)
                {
                    Native.Send(Native.Key(Native.VK_CAPITAL, false, Native.Marker), Native.Key(Native.VK_CAPITAL, true, Native.Marker));
                }
            }
            if (hook != IntPtr.Zero) Native.UnhookWindowsHookEx(hook);
        }

        private IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode >= 0)
            {
                var info = (Native.KBDLLHOOKSTRUCT)Marshal.PtrToStructure(lParam, typeof(Native.KBDLLHOOKSTRUCT));
                int message = wParam.ToInt32();
                bool down = message == Native.WM_KEYDOWN || message == Native.WM_SYSKEYDOWN;
                bool ours = info.dwExtraInfo == Native.Marker;
                var result = Machine.Process((int)info.vkCode, down, ours);
                if (result.ReplayCapsLock)
                {
                    // Injecting from inside the hook callback can deadlock: do it after we return.
                    Native.PostThreadMessage(threadId, MsgReplayCapsLock, IntPtr.Zero, IntPtr.Zero);
                }
                if (result.TriggerSlot >= 0)
                {
                    int slot = result.TriggerSlot;
                    ui.Post(_ => onTrigger(slot), null);
                }
                if (result.Swallow) return new IntPtr(1);
            }
            return Native.CallNextHookEx(hook, nCode, wParam, lParam);
        }

        public void Dispose()
        {
            if (threadId != 0) Native.PostThreadMessage(threadId, Native.WM_QUIT, IntPtr.Zero, IntPtr.Zero);
        }
    }
}
