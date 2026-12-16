using System;
using System.IO;
using System.Text;
using Microsoft.Win32;

namespace HotPaste
{
    internal static class Paths
    {
        // Local, not roaming: on a domain PC the roaming profile is copied to a server at sign-out.
        public static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "HotPaste");
        public static readonly string Settings = Path.Combine(Folder, "settings.json");
        public static readonly string LogFile = Path.Combine(Folder, "HotPaste.log");
    }

    internal static class SettingsStore
    {
        /// <summary>Missing file: defaults (first run). Broken file: kept as a backup, defaults used.</summary>
        public static AppSettings Load(string path, out bool firstRun)
        {
            firstRun = !File.Exists(path);
            if (firstRun) return AppSettings.Defaults();
            try
            {
                return AppSettings.FromJson(File.ReadAllText(path, Encoding.UTF8));
            }
            catch (Exception e)
            {
                var backup = path + ".broken-" + DateTime.Now.ToString("yyyyMMdd-HHmmss");
                try { File.Copy(path, backup, true); } catch { }
                Log.Write("settings unreadable (" + e.Message + "), backup " + backup);
                return AppSettings.Defaults();
            }
        }

        /// <summary>Atomic: a crash mid-write never leaves a half-written file.</summary>
        public static void Save(string path, AppSettings settings)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            var temp = path + ".tmp";
            File.WriteAllText(temp, settings.ToJson(), new UTF8Encoding(false));
            if (File.Exists(path)) File.Replace(temp, path, null);
            else File.Move(temp, path);
        }
    }

    internal static class Autostart
    {
        private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string Name = "HotPaste";

        private static string Command
        {
            get { return "\"" + System.Windows.Forms.Application.ExecutablePath + "\""; }
        }

        public static bool Enabled
        {
            get
            {
                using (var key = Registry.CurrentUser.OpenSubKey(RunKey))
                    return key != null && key.GetValue(Name) != null;
            }
            set
            {
                using (var key = Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (value) key.SetValue(Name, Command);
                    else key.DeleteValue(Name, false);
                }
            }
        }

        /// <summary>The exe was moved since autostart was turned on: point the entry at the new place.</summary>
        public static void RefreshPath()
        {
            using (var key = Registry.CurrentUser.OpenSubKey(RunKey, true))
            {
                var current = key == null ? null : key.GetValue(Name) as string;
                if (current != null && current != Command) key.SetValue(Name, Command);
            }
        }
    }

    internal static class Log
    {
        private static readonly object Gate = new object();

        /// <summary>Events only (start, errors); never keys, phrases or clipboard content. Capped at 512 KB.</summary>
        public static void Write(string message)
        {
            try
            {
                lock (Gate)
                {
                    Directory.CreateDirectory(Paths.Folder);
                    var info = new FileInfo(Paths.LogFile);
                    if (info.Exists && info.Length > 512 * 1024) info.Delete();
                    File.AppendAllText(Paths.LogFile, DateTime.Now.ToString("s") + " " + message + Environment.NewLine);
                }
            }
            catch
            {
                // logging must never break the app
            }
        }
    }
}
