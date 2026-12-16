using System;
using System.Threading;
using System.Windows.Forms;

namespace HotPaste
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            // Hook triggers and timers must land on this (UI) thread, which owns the clipboard window.
            SynchronizationContext.SetSynchronizationContext(new WindowsFormsSynchronizationContext());

            if (Array.IndexOf(args, "--selftest") >= 0) return SelfTest.Run(Array.IndexOf(args, "--quiet") >= 0);

            bool created;
            using (var mutex = new Mutex(true, @"Local\HotPaste.Instance", out created))
            using (var showSettings = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\HotPaste.ShowSettings"))
            {
                if (!created)
                {
                    // Already running: launching the exe again opens its settings.
                    showSettings.Set();
                    return 0;
                }
                Application.Run(new TrayApp(showSettings));
                GC.KeepAlive(mutex);
            }
            return 0;
        }
    }
}
