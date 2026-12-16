using System;
using System.Drawing;
using System.Windows.Forms;

namespace HotPaste
{
    /// <summary>Modifier choice + one multi-line field per slot. Every change is saved automatically.</summary>
    internal sealed class SettingsForm : Form
    {
        private readonly string path;
        private readonly Action<AppSettings> onSaved;
        private readonly ComboBox modifier = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 380 };
        private readonly Label intro = new Label { AutoSize = true, MaximumSize = new Size(560, 0), ForeColor = SystemColors.GrayText };
        private readonly Label[] keyLabels = new Label[Slots.Count];
        private readonly TextBox[] fields = new TextBox[Slots.Count];
        private readonly CheckBox autostart = new CheckBox { Text = "Start with Windows", AutoSize = true };
        private readonly Label status = new Label { AutoSize = true, ForeColor = SystemColors.GrayText };
        private readonly Timer saveTimer = new Timer { Interval = 600 };
        private bool loading;
        private bool dirty;

        public SettingsForm(string path, Action<AppSettings> onSaved)
        {
            this.path = path;
            this.onSaved = onSaved;
            Text = "HotPaste: phrases";
            Font = SystemFonts.MessageBoxFont;
            AutoScaleMode = AutoScaleMode.Dpi;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = true;
            StartPosition = FormStartPosition.CenterScreen;
            AutoSize = true;
            AutoSizeMode = AutoSizeMode.GrowAndShrink;
            ShowInTaskbar = true;
            Icon = AppIcon.Load();

            foreach (var mode in Modes.All) modifier.Items.Add(Modes.Description(mode));

            var top = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 0, 0, 8) };
            top.Controls.Add(new Label { Text = "Hotkey:", AutoSize = true, Anchor = AnchorStyles.Left, Margin = new Padding(0, 6, 8, 0) });
            top.Controls.Add(modifier);

            var grid = new TableLayoutPanel { AutoSize = true, ColumnCount = 2, RowCount = Slots.Count, Margin = new Padding(0, 8, 0, 8) };
            grid.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            grid.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            for (int i = 0; i < Slots.Count; i++)
            {
                keyLabels[i] = new Label { AutoSize = true, Anchor = AnchorStyles.Right, Margin = new Padding(0, 0, 10, 0) };
                fields[i] = new TextBox
                {
                    Multiline = true,
                    AcceptsReturn = true, // Enter: line break inside the phrase; Tab: next field
                    ScrollBars = ScrollBars.Vertical,
                    Width = 440,
                    Height = Font.Height * 2 + 10,
                    Margin = new Padding(0, 3, 0, 3),
                };
                fields[i].TextChanged += (s, e) => Changed();
                grid.Controls.Add(keyLabels[i], 0, i);
                grid.Controls.Add(fields[i], 1, i);
            }

            var root = new TableLayoutPanel { AutoSize = true, ColumnCount = 1, Padding = new Padding(16), Dock = DockStyle.Fill };
            root.Controls.Add(top);
            root.Controls.Add(intro);
            root.Controls.Add(grid);
            root.Controls.Add(autostart);
            root.Controls.Add(status);
            Controls.Add(root);

            modifier.SelectedIndexChanged += (s, e) =>
            {
                UpdateLabels();
                Changed();
                if (!loading) Save(); // a mode switch should apply at once
            };
            autostart.CheckedChanged += (s, e) =>
            {
                if (loading) return;
                try { Autostart.Enabled = autostart.Checked; }
                catch (Exception ex) { SetStatus("Could not change autostart: " + ex.Message, true); }
            };
            saveTimer.Tick += (s, e) => Save();
        }

        /// <summary>Fields from the settings currently in effect.</summary>
        public void Fill(AppSettings settings)
        {
            loading = true;
            modifier.SelectedIndex = (int)settings.Mode;
            for (int i = 0; i < Slots.Count; i++) fields[i].Text = PhraseText.ToCrLf(settings.Phrases[i]);
            autostart.Checked = Autostart.Enabled;
            UpdateLabels();
            SetStatus("Changes are saved automatically.", false);
            dirty = false;
            loading = false;
        }

        public TextBox Field(int slot) { return fields[slot]; }
        public ComboBox ModifierBox { get { return modifier; } }

        private void UpdateLabels()
        {
            var mode = (ModifierMode)Math.Max(0, modifier.SelectedIndex);
            var prefix = Modes.KeyLabel(mode);
            for (int i = 0; i < Slots.Count; i++) keyLabels[i].Text = prefix + " + " + Slots.Digits[i];
            var how = mode == ModifierMode.CapsLock
                ? "hold CapsLock and press a digit. A short CapsLock tap still toggles caps."
                : "press " + prefix + " and a digit.";
            intro.Text = "Put the cursor in any input field and " + how + "\nAn empty row turns that hotkey off. Enter: line break inside a phrase. Tab: next field.";
        }

        private void Changed()
        {
            if (loading) return;
            dirty = true;
            saveTimer.Stop();
            saveTimer.Start();
        }

        public void Save()
        {
            saveTimer.Stop();
            if (!dirty) return;
            var settings = new AppSettings { Mode = (ModifierMode)Math.Max(0, modifier.SelectedIndex) };
            for (int i = 0; i < Slots.Count; i++) settings.Phrases[i] = fields[i].Text;
            settings = settings.Sanitized();
            try
            {
                SettingsStore.Save(path, settings);
                dirty = false;
                SetStatus("Saved.", false);
                onSaved(settings);
            }
            catch (Exception e)
            {
                SetStatus("Could not save: " + e.Message, true);
            }
        }

        private void SetStatus(string text, bool error)
        {
            status.Text = text;
            status.ForeColor = error ? Color.Firebrick : SystemColors.GrayText;
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            Save();
            if (e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true; // keep running in the tray
                Hide();
            }
            base.OnFormClosing(e);
        }
    }
}
