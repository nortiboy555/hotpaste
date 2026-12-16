using System;
using System.Drawing;
using System.Threading;
using System.Windows.Forms;

namespace HotPaste
{
    internal static class AppIcon
    {
        public static Icon Load(Size? size = null)
        {
            using (var stream = typeof(AppIcon).Assembly.GetManifestResourceStream("HotPaste.ico"))
            {
                if (stream == null) return SystemIcons.Application;
                return size.HasValue ? new Icon(stream, size.Value) : new Icon(stream);
            }
        }
    }

    /// <summary>Tray icon, menu, hook and paster. Lives for the whole session.</summary>
    internal sealed class TrayApp : ApplicationContext
    {
        private readonly NotifyIcon tray;
        private readonly KeyboardHook hook;
        private readonly ClipboardPaster paster = new ClipboardPaster();
        private readonly SettingsForm settingsForm;
        private readonly ToolStripMenuItem autostartItem;
        private readonly RegisteredWaitHandle showRequest;
        private AppSettings settings;

        public TrayApp(EventWaitHandle showSettingsSignal)
        {
            bool firstRun;
            settings = SettingsStore.Load(Paths.Settings, out firstRun);
            if (firstRun)
            {
                try { SettingsStore.Save(Paths.Settings, settings); } catch (Exception e) { Log.Write("cannot write settings: " + e.Message); }
            }

            hook = new KeyboardHook(Insert);
            Apply(settings);
            Log.Write("started, hook installed=" + hook.Installed);

            settingsForm = new SettingsForm(Paths.Settings, Apply);

            var menu = new ContextMenuStrip();
            var settingsItem = new ToolStripMenuItem("Settings…", null, (s, e) => ShowSettings());
            settingsItem.Font = new Font(settingsItem.Font, FontStyle.Bold);
            autostartItem = new ToolStripMenuItem("Start with Windows", null, (s, e) => ToggleAutostart());
            menu.Items.Add(settingsItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(autostartItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("Exit HotPaste", null, (s, e) => ExitThread()));
            menu.Opening += (s, e) => autostartItem.Checked = Autostart.Enabled;

            tray = new NotifyIcon
            {
                Icon = AppIcon.Load(SystemInformation.SmallIconSize),
                Text = "HotPaste",
                ContextMenuStrip = menu,
                Visible = true,
            };
            tray.DoubleClick += (s, e) => ShowSettings();

            try { Autostart.RefreshPath(); } catch { }

            // A second launch of HotPaste.exe asks this instance to open the settings.
            var ui = SynchronizationContext.Current;
            showRequest = ThreadPool.RegisterWaitForSingleObject(showSettingsSignal,
                (state, timedOut) => ui.Post(_ => ShowSettings(), null), null, Timeout.Infinite, false);

            if (!hook.Installed)
            {
                tray.ShowBalloonTip(10000, "HotPaste", "Could not start listening for hotkeys. Restart HotPaste.", ToolTipIcon.Error);
            }
            else if (firstRun)
            {
                ShowSettings();
                tray.ShowBalloonTip(8000, "HotPaste is running",
                    "The HotPaste icon is in the notification area (next to the clock). Hold CapsLock and press 1 to insert the first phrase.",
                    ToolTipIcon.Info);
            }
        }

        private void Apply(AppSettings updated)
        {
            settings = updated;
            hook.Machine.Configure(updated.Mode, updated.EnabledSlots());
        }

        private void Insert(int slot)
        {
            var text = settings.Phrases[slot];
            if (string.IsNullOrEmpty(text)) return;
            paster.Insert(text);
        }

        private void ShowSettings()
        {
            if (!settingsForm.Visible) settingsForm.Fill(settings);
            settingsForm.Show();
            if (settingsForm.WindowState == FormWindowState.Minimized) settingsForm.WindowState = FormWindowState.Normal;
            settingsForm.Activate();
        }

        private void ToggleAutostart()
        {
            try
            {
                Autostart.Enabled = !Autostart.Enabled;
            }
            catch (Exception e)
            {
                MessageBox.Show("Could not change autostart: " + e.Message, "HotPaste", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        protected override void ExitThreadCore()
        {
            settingsForm.Save();
            showRequest.Unregister(null);
            hook.Dispose();
            paster.Dispose();
            tray.Visible = false;
            tray.Dispose();
            Log.Write("exit");
            base.ExitThreadCore();
        }
    }
}
