// Pure logic with no Windows dependencies: unit-tested on any OS (see tests/).
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;

namespace HotPaste
{
    public enum ModifierMode
    {
        CapsLock = 0,
        CtrlShift = 1,
        CtrlAlt = 2,
    }

    public static class Modes
    {
        public static readonly ModifierMode[] All = { ModifierMode.CapsLock, ModifierMode.CtrlShift, ModifierMode.CtrlAlt };

        public static string Id(ModifierMode mode)
        {
            switch (mode)
            {
                case ModifierMode.CtrlShift: return "CtrlShift";
                case ModifierMode.CtrlAlt: return "CtrlAlt";
                default: return "CapsLock";
            }
        }

        public static ModifierMode Parse(string id)
        {
            foreach (var mode in All)
                if (string.Equals(Id(mode), id, StringComparison.OrdinalIgnoreCase)) return mode;
            return ModifierMode.CapsLock;
        }

        /// <summary>Prefix shown next to each digit, e.g. "Caps + 1".</summary>
        public static string KeyLabel(ModifierMode mode)
        {
            switch (mode)
            {
                case ModifierMode.CtrlShift: return "Ctrl+Shift";
                case ModifierMode.CtrlAlt: return "Ctrl+Alt";
                default: return "Caps";
            }
        }

        public static string Description(ModifierMode mode)
        {
            switch (mode)
            {
                case ModifierMode.CtrlShift: return "Ctrl+Shift + digit (replaces Excel's Ctrl+Shift+1…6 formats)";
                case ModifierMode.CtrlAlt: return "Ctrl+Alt + digit (not for AltGr layouts: PT, DE, PL…)";
                default: return "CapsLock + digit (recommended)";
            }
        }
    }

    /// <summary>The ten phrase slots, in keyboard order: 1 2 3 4 5 6 7 8 9 0.</summary>
    public static class Slots
    {
        public const int Count = 10;
        public static readonly string[] Digits = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0" };

        /// <summary>Slot for a top-row digit virtual key (0x30..0x39), or -1.</summary>
        public static int FromVirtualKey(int vk)
        {
            if (vk == 0x30) return 9;
            if (vk >= 0x31 && vk <= 0x39) return vk - 0x31;
            return -1;
        }
    }

    public static class PhraseText
    {
        /// <summary>Stored form: leading/trailing line breaks dropped (a stray Enter would send a chat message).</summary>
        public static string Normalize(string text)
        {
            return (text ?? "").Trim('\r', '\n');
        }

        /// <summary>Windows controls expect CRLF; a lone LF pastes as nothing in many of them.</summary>
        public static string ToCrLf(string text)
        {
            return (text ?? "").Replace("\r\n", "\n").Replace("\r", "\n").Replace("\n", "\r\n");
        }
    }

    [DataContract]
    public sealed class AppSettings
    {
        [DataMember(Name = "modifier", Order = 1)]
        public string ModifierId = Modes.Id(ModifierMode.CapsLock);

        /// <summary>Index 0 is key 1 ... index 9 is key 0. Empty string: slot off.</summary>
        [DataMember(Name = "phrases", Order = 2)]
        public string[] Phrases = new string[Slots.Count];

        public ModifierMode Mode
        {
            get { return Modes.Parse(ModifierId); }
            set { ModifierId = Modes.Id(value); }
        }

        public static AppSettings Defaults()
        {
            var s = new AppSettings();
            s.Phrases = new[] { "Good morning!", "Thanks, got it. I will reply today.", "Best regards,\r\nFirst Last", "", "", "", "", "", "", "" };
            return s;
        }

        public bool[] EnabledSlots()
        {
            var enabled = new bool[Slots.Count];
            for (int i = 0; i < Slots.Count; i++) enabled[i] = !string.IsNullOrEmpty(Phrases[i]);
            return enabled;
        }

        /// <summary>Repairs whatever came from disk: missing or short arrays, nulls, unknown modifier.</summary>
        public AppSettings Sanitized()
        {
            var phrases = new string[Slots.Count];
            for (int i = 0; i < Slots.Count; i++)
                phrases[i] = PhraseText.Normalize(Phrases != null && i < Phrases.Length ? Phrases[i] : "");
            return new AppSettings { ModifierId = Modes.Id(Modes.Parse(ModifierId)), Phrases = phrases };
        }

        public string ToJson()
        {
            var serializer = new DataContractJsonSerializer(typeof(AppSettings));
            using (var stream = new MemoryStream())
            {
                using (var writer = JsonReaderWriterFactory.CreateJsonWriter(stream, new UTF8Encoding(false), false, true, "  "))
                {
                    serializer.WriteObject(writer, Sanitized());
                }
                return Encoding.UTF8.GetString(stream.ToArray());
            }
        }

        /// <summary>Throws on malformed JSON so the caller can keep a backup instead of overwriting it.</summary>
        public static AppSettings FromJson(string json)
        {
            var serializer = new DataContractJsonSerializer(typeof(AppSettings));
            using (var stream = new MemoryStream(Encoding.UTF8.GetBytes(json)))
            {
                var loaded = (AppSettings)serializer.ReadObject(stream);
                if (loaded == null) throw new SerializationException("empty settings");
                return loaded.Sanitized();
            }
        }
    }

    public struct HookResult
    {
        public bool Swallow;
        /// <summary>Slot to insert, or -1.</summary>
        public int TriggerSlot;
        /// <summary>CapsLock was tapped alone: replay it so it still toggles caps.</summary>
        public bool ReplayCapsLock;

        public static readonly HookResult Pass = new HookResult { TriggerSlot = -1 };
        public static readonly HookResult Eat = new HookResult { Swallow = true, TriggerSlot = -1 };
    }

    /// <summary>
    /// Decides for every physical key event whether it is part of a hotkey. Runs on the hook thread
    /// only; configuration comes in as an immutable snapshot.
    /// </summary>
    public sealed class HotkeyStateMachine
    {
        public const int VkShift = 0x10, VkControl = 0x11, VkMenu = 0x12, VkCapital = 0x14;
        public const int VkLShift = 0xA0, VkRShift = 0xA1, VkLControl = 0xA2, VkRControl = 0xA3;
        public const int VkLMenu = 0xA4, VkRMenu = 0xA5, VkLWin = 0x5B, VkRWin = 0x5C;

        private sealed class Config
        {
            public ModifierMode Mode;
            public bool[] Enabled;
        }

        private volatile Config config = new Config { Mode = ModifierMode.CapsLock, Enabled = new bool[Slots.Count] };
        private ModifierMode stateMode = ModifierMode.CapsLock;
        private readonly HashSet<int> held = new HashSet<int>();
        private readonly HashSet<int> swallowedDigits = new HashSet<int>();
        private bool capsHeld;
        private bool capsUsed;

        /// <summary>Thread-safe: called from the UI thread when settings change.</summary>
        public void Configure(ModifierMode mode, bool[] enabled)
        {
            config = new Config { Mode = mode, Enabled = (bool[])enabled.Clone() };
        }

        /// <param name="ours">Events we injected ourselves (Ctrl+V, CapsLock replay) pass untouched.</param>
        public HookResult Process(int vk, bool down, bool ours)
        {
            if (ours) return HookResult.Pass;
            var cfg = config;
            if (cfg.Mode != stateMode)
            {
                stateMode = cfg.Mode;
                capsHeld = false;
                capsUsed = false;
            }

            if (IsModifier(vk))
            {
                if (down) held.Add(vk); else held.Remove(vk);
                if (down && capsHeld) capsUsed = true;
                return HookResult.Pass;
            }

            if (vk == VkCapital && cfg.Mode == ModifierMode.CapsLock)
            {
                if (down)
                {
                    if (!capsHeld)
                    {
                        capsHeld = true;
                        capsUsed = false;
                    }
                    return HookResult.Eat; // auto-repeat included
                }
                var replay = capsHeld && !capsUsed;
                capsHeld = false;
                return new HookResult { Swallow = true, TriggerSlot = -1, ReplayCapsLock = replay };
            }

            // CapsLock held while any other key goes down was used as a modifier: no caps toggle on release.
            if (down && capsHeld) capsUsed = true;

            var slot = Slots.FromVirtualKey(vk);
            if (slot >= 0)
            {
                if (!down) return swallowedDigits.Remove(vk) ? HookResult.Eat : HookResult.Pass;
                if (swallowedDigits.Contains(vk)) return HookResult.Eat; // auto-repeat of a hotkey press
                if (ComboHeld(cfg.Mode))
                {
                    if (cfg.Enabled[slot])
                    {
                        swallowedDigits.Add(vk);
                        return new HookResult { Swallow = true, TriggerSlot = slot };
                    }
                }
                return HookResult.Pass;
            }

            return HookResult.Pass;
        }

        private static bool IsModifier(int vk)
        {
            switch (vk)
            {
                case VkShift: case VkControl: case VkMenu:
                case VkLShift: case VkRShift: case VkLControl: case VkRControl:
                case VkLMenu: case VkRMenu: case VkLWin: case VkRWin:
                    return true;
                default:
                    return false;
            }
        }

        private bool Any(params int[] keys)
        {
            foreach (var k in keys) if (held.Contains(k)) return true;
            return false;
        }

        private bool ComboHeld(ModifierMode mode)
        {
            bool ctrl = Any(VkLControl, VkRControl, VkControl);
            bool shift = Any(VkLShift, VkRShift, VkShift);
            bool win = Any(VkLWin, VkRWin);
            bool leftAlt = Any(VkLMenu, VkMenu);
            bool rightAlt = held.Contains(VkRMenu); // AltGr: never a hotkey, it types characters
            switch (mode)
            {
                case ModifierMode.CtrlShift: return ctrl && shift && !leftAlt && !rightAlt && !win;
                case ModifierMode.CtrlAlt: return ctrl && leftAlt && !rightAlt && !shift && !win;
                default: return capsHeld && !ctrl && !shift && !leftAlt && !rightAlt && !win;
            }
        }
    }
}
