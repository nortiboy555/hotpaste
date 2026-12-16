using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace HotPaste
{
    /// <summary>
    /// HotPaste.exe --selftest [--quiet]: end-to-end check in the test's own window (~15 s).
    /// Key presses are injected only while that window has focus; the user's clipboard and the
    /// CapsLock state are restored at the end. Results: a message box (unless --quiet), the console
    /// and %TEMP%\HotPaste-selftest.txt. Exit code 0 = all passed.
    /// </summary>
    internal static class SelfTest
    {
        private const string Phrase1 = "Olá, mundo! 👋 «ção» naïve\nsecond line";
        private const string Phrase2 = "second";
        private static readonly string ResultFile = Path.Combine(Path.GetTempPath(), "HotPaste-selftest.txt");

        private static readonly List<string> lines = new List<string>();
        private static int failures;
        private static Form form;
        private static TextBox box;
        private static KeyboardHook hook;
        private static ClipboardPaster paster;
        private static AppSettings settings;

        public static int Run(bool quiet)
        {
            Native.AttachConsole(-1);
            form = new Form { Text = "HotPaste self-test", Width = 640, Height = 320, StartPosition = FormStartPosition.CenterScreen, TopMost = true };
            box = new TextBox { Multiline = true, Dock = DockStyle.Fill, AcceptsReturn = true, Font = new System.Drawing.Font("Segoe UI", 11) };
            form.Controls.Add(box);
            form.Shown += async (s, e) =>
            {
                try
                {
                    await RunSteps();
                }
                catch (Exception ex)
                {
                    Check("no exception", false, ex.ToString());
                }
                Out(failures == 0 ? "RESULT PASS" : "RESULT FAIL (" + failures + ")");
                File.WriteAllText(ResultFile, string.Join(Environment.NewLine, lines), new UTF8Encoding(true));
                hook.Dispose();
                paster.Dispose();
                if (!quiet)
                {
                    MessageBox.Show(form, string.Join(Environment.NewLine, lines) + Environment.NewLine + Environment.NewLine + "Saved to: " + ResultFile,
                        "HotPaste self-test", MessageBoxButtons.OK, failures == 0 ? MessageBoxIcon.Information : MessageBoxIcon.Warning);
                }
                form.Close();
            };
            Application.Run(form);
            return failures == 0 ? 0 : 1;
        }

        private static async Task RunSteps()
        {
            settings = new AppSettings { Mode = ModifierMode.CapsLock };
            settings.Phrases = new[] { Phrase1, Phrase2, "", "", "", "", "", "", "", "" };
            settings = settings.Sanitized();
            hook = new KeyboardHook(slot => paster.Insert(settings.Phrases[slot]));
            paster = new ClipboardPaster();
            hook.Machine.Configure(settings.Mode, settings.EnabledSlots());
            Check("keyboard hook installed", hook.Installed);

            var userClipboard = paster.Backup();
            bool capsBefore = Control.IsKeyLocked(Keys.CapsLock);
            try
            {
                form.Activate();
                Native.SetForegroundWindow(form.Handle);
                box.Focus();
                bool focused = await WaitUntil(3000, () => Form.ActiveForm == form && box.Focused);
                Check("test window has focus", focused);
                if (!focused) return; // never inject keys into another app

                // 1. CapsLock+1 pastes; CapsLock state does not change; clipboard comes back.
                SetSentinel();
                await Expect(() => Press(Native.VK_CAPITAL, '1'), PhraseText.ToCrLf(Phrase1), "CapsLock+1 pastes the phrase");
                Check("CapsLock state unchanged by the hotkey", Control.IsKeyLocked(Keys.CapsLock) == capsBefore);
                await Task.Delay(900);
                Check("clipboard restored (text + custom binary format)", SentinelIntact());

                // 2. Two quick presses while holding CapsLock.
                await Expect(() => Send(Down(Native.VK_CAPITAL), Down('1'), Up('1'), Down('1'), Up('1'), Up(Native.VK_CAPITAL)),
                    PhraseText.ToCrLf(Phrase1) + PhraseText.ToCrLf(Phrase1), "double press pastes twice");
                await Task.Delay(900);
                Check("clipboard restored after double press", SentinelIntact());

                // 3. Empty clipboard stays empty.
                Clipboard.Clear();
                await Expect(() => Press(Native.VK_CAPITAL, '1'), PhraseText.ToCrLf(Phrase1), "paste with empty clipboard");
                await Task.Delay(900);
                var formats = Clipboard.GetDataObject();
                Check("empty clipboard restored as empty", formats == null || formats.GetFormats().Length == 0);

                // 4. Password-manager content is not brought back.
                var secret = new DataObject();
                secret.SetText("secret");
                secret.SetData("ExcludeClipboardContentFromMonitorProcessing", new MemoryStream(new byte[] { 0 }));
                Clipboard.SetDataObject(secret, true);
                await Expect(() => Press(Native.VK_CAPITAL, '1'), PhraseText.ToCrLf(Phrase1), "paste over a password");
                await Task.Delay(900);
                Check("password not restored to the clipboard", Clipboard.GetText() != "secret");

                // 5. CapsLock tapped alone still toggles caps (twice, so the state ends as it began).
                Send(Down(Native.VK_CAPITAL), Up(Native.VK_CAPITAL));
                bool toggled = await WaitUntil(1500, () => Control.IsKeyLocked(Keys.CapsLock) != capsBefore);
                Check("CapsLock tap toggles caps", toggled);
                Send(Down(Native.VK_CAPITAL), Up(Native.VK_CAPITAL));
                await WaitUntil(1500, () => Control.IsKeyLocked(Keys.CapsLock) == capsBefore);

                // 6. Keys that are not hotkeys go through unchanged.
                await Expect(() => Press(Native.VK_CAPITAL, '5'), "5", "CapsLock+5 with an empty slot types 5");
                Check("...and does not toggle caps", Control.IsKeyLocked(Keys.CapsLock) == capsBefore);
                await Expect(() => Send(Down('1'), Up('1')), "1", "plain 1 types 1");

                // 7. Other modifier modes.
                SetSentinel();
                hook.Machine.Configure(ModifierMode.CtrlShift, settings.EnabledSlots());
                await Expect(() => Send(Down(HotkeyStateMachine.VkLControl), Down(HotkeyStateMachine.VkLShift), Down('2'), Up('2'),
                    Up(HotkeyStateMachine.VkLShift), Up(HotkeyStateMachine.VkLControl)), Phrase2, "Ctrl+Shift+2 pastes");
                hook.Machine.Configure(ModifierMode.CtrlAlt, settings.EnabledSlots());
                await Expect(() => Send(Down(HotkeyStateMachine.VkLControl), Down(HotkeyStateMachine.VkLMenu), Down('2'), Up('2'),
                    Up(HotkeyStateMachine.VkLMenu), Up(HotkeyStateMachine.VkLControl)), Phrase2, "Ctrl+Alt+2 pastes");
                box.Text = "";
                Send(Down(HotkeyStateMachine.VkRMenu), Down('2'), Up('2'), Up(HotkeyStateMachine.VkRMenu));
                await Task.Delay(600);
                Check("AltGr+2 is not a hotkey", box.Text != Phrase2, "got " + box.Text);
                await Task.Delay(900);
                Check("clipboard restored (other modes)", SentinelIntact());

                // 8. Settings window: autosave to a temporary file.
                await SettingsWindowSteps();
            }
            finally
            {
                if (Control.IsKeyLocked(Keys.CapsLock) != capsBefore) Native.Send(
                    Native.Key(Native.VK_CAPITAL, false, Native.Marker), Native.Key(Native.VK_CAPITAL, true, Native.Marker));
                paster.RestoreBackup(userClipboard);
            }
        }

        private static async Task SettingsWindowSteps()
        {
            var path = Path.Combine(Path.GetTempPath(), "HotPaste-selftest-" + Guid.NewGuid().ToString("N") + ".json");
            try
            {
                AppSettings saved = null;
                using (var f = new SettingsForm(path, s => saved = s))
                {
                    f.Fill(AppSettings.Defaults());
                    f.Field(4).Text = "five\r\nlines\r\n";
                    f.Field(0).Text = "";
                    bool done = await WaitUntil(3000, () => saved != null);
                    Check("settings autosave", done && File.Exists(path));
                    var loaded = AppSettings.FromJson(File.ReadAllText(path, Encoding.UTF8));
                    Check("phrase 5 saved, trailing line break dropped", loaded.Phrases[4] == "five\r\nlines", loaded.Phrases[4]);
                    Check("cleared phrase 1 is off", loaded.Phrases[0] == "" && !loaded.EnabledSlots()[0]);
                    Check("phrase 2 kept", loaded.Phrases[1] == AppSettings.Defaults().Phrases[1]);
                    saved = null;
                    f.ModifierBox.SelectedIndex = (int)ModifierMode.CtrlShift;
                    Check("modifier change saved at once", saved != null && AppSettings.FromJson(File.ReadAllText(path, Encoding.UTF8)).Mode == ModifierMode.CtrlShift);
                }
            }
            finally
            {
                try { File.Delete(path); } catch { }
            }
        }

        // MARK: helpers

        private static Native.INPUT Down(int vk) { return Native.Key(vk, false, UIntPtr.Zero); }
        private static Native.INPUT Up(int vk) { return Native.Key(vk, true, UIntPtr.Zero); }

        /// <summary>
        /// Unmarked input: goes through the hook exactly like the physical keyboard. Focus is checked
        /// before every injection; if the user switched windows, the test stops instead of typing there.
        /// </summary>
        private static void Send(params Native.INPUT[] inputs)
        {
            if (Form.ActiveForm != form || !box.Focused) throw new InvalidOperationException("test window lost focus: stopped so no key goes to another app");
            Native.SendInput((uint)inputs.Length, inputs, System.Runtime.InteropServices.Marshal.SizeOf(typeof(Native.INPUT)));
        }

        private static void Press(int modifier, char digit)
        {
            Send(Down(modifier), Down(digit), Up(digit), Up(modifier));
        }

        private static async Task Expect(Action press, string expected, string name)
        {
            box.Text = "";
            press();
            bool ok = await WaitUntil(3000, () => box.Text == expected);
            Check(name, ok, "got " + Escape(box.Text));
        }

        private static async Task<bool> WaitUntil(int timeoutMs, Func<bool> condition)
        {
            var watch = Stopwatch.StartNew();
            while (watch.ElapsedMilliseconds < timeoutMs)
            {
                if (condition()) return true;
                await Task.Delay(50);
            }
            return condition();
        }

        private const string SentinelFormat = "HotPaste.SelfTest";
        private static readonly string SentinelText = "ORIGINAL-CLIPBOARD-" + Guid.NewGuid().ToString("N");
        private static readonly byte[] SentinelBytes = { 0x00, 0xFF, 0x10, 0x42 };

        private static void SetSentinel()
        {
            var data = new DataObject();
            data.SetText(SentinelText);
            data.SetData(SentinelFormat, new MemoryStream(SentinelBytes));
            Clipboard.SetDataObject(data, true);
        }

        private static bool SentinelIntact()
        {
            if (Clipboard.GetText() != SentinelText) return false;
            var stream = Clipboard.GetData(SentinelFormat) as MemoryStream;
            if (stream == null) return false;
            var bytes = stream.ToArray();
            if (bytes.Length < SentinelBytes.Length) return false;
            for (int i = 0; i < SentinelBytes.Length; i++) if (bytes[i] != SentinelBytes[i]) return false;
            return true;
        }

        private static string Escape(string s)
        {
            return "\"" + (s ?? "").Replace("\r", "\\r").Replace("\n", "\\n") + "\"";
        }

        private static void Check(string name, bool ok, string detail = "")
        {
            if (!ok) failures++;
            Out((ok ? "PASS " : "FAIL ") + name + (ok || detail.Length == 0 ? "" : ": " + detail));
        }

        private static void Out(string line)
        {
            lines.Add(line);
            Console.WriteLine(line);
        }
    }
}
