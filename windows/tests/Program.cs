using System;
using HotPaste;

internal static class Program
{
    private static int failures, passed;

    private static void Expect(bool ok, string name)
    {
        if (ok) passed++;
        else { failures++; Console.WriteLine("FAIL " + name); }
    }

    private const int Caps = HotkeyStateMachine.VkCapital, LCtrl = HotkeyStateMachine.VkLControl, LShift = HotkeyStateMachine.VkLShift;
    private const int LAlt = HotkeyStateMachine.VkLMenu, RAlt = HotkeyStateMachine.VkRMenu, LWin = HotkeyStateMachine.VkLWin;
    private const int K1 = 0x31, K2 = 0x32, K5 = 0x35, K0 = 0x30, KA = 0x41;

    private static HotkeyStateMachine Machine(ModifierMode mode, params int[] enabledSlots)
    {
        var m = new HotkeyStateMachine();
        var enabled = new bool[Slots.Count];
        foreach (var s in enabledSlots) enabled[s] = true;
        m.Configure(mode, enabled);
        return m;
    }

    private static string R(HookResult r)
    {
        return (r.Swallow ? "eat" : "pass") + (r.TriggerSlot >= 0 ? " slot" + r.TriggerSlot : "") + (r.ReplayCapsLock ? " replay" : "");
    }

    private static void Seq(HotkeyStateMachine m, string name, params object[] steps)
    {
        // steps: vk (int), down (bool), expected (string) triples
        for (int i = 0; i < steps.Length; i += 3)
        {
            var got = R(m.Process((int)steps[i], (bool)steps[i + 1], false));
            Expect(got == (string)steps[i + 2], name + " step " + (i / 3 + 1) + ": expected '" + steps[i + 2] + "', got '" + got + "'");
        }
    }

    private static int Main()
    {
        // Slots
        Expect(Slots.FromVirtualKey(0x31) == 0 && Slots.FromVirtualKey(0x39) == 8 && Slots.FromVirtualKey(0x30) == 9, "digit -> slot");
        Expect(Slots.FromVirtualKey(0x60) == -1 && Slots.FromVirtualKey(KA) == -1, "non-digits are not slots");

        // CapsLock mode
        var m = Machine(ModifierMode.CapsLock, 0, 9);
        Seq(m, "caps+1", Caps, true, "eat", K1, true, "eat slot0", K1, false, "eat", Caps, false, "eat");
        Seq(m, "caps tap toggles", Caps, true, "eat", Caps, false, "eat replay");
        Seq(m, "caps auto-repeat", Caps, true, "eat", Caps, true, "eat", Caps, true, "eat", Caps, false, "eat replay");
        Seq(m, "caps+0 is slot 9", Caps, true, "eat", K0, true, "eat slot9", K0, false, "eat", Caps, false, "eat");
        Seq(m, "caps+5 empty slot passes, no toggle", Caps, true, "eat", K5, true, "pass", K5, false, "pass", Caps, false, "eat");
        Seq(m, "caps+a passes, no toggle", Caps, true, "eat", KA, true, "pass", KA, false, "pass", Caps, false, "eat");
        Seq(m, "plain 1", K1, true, "pass", K1, false, "pass");
        Seq(m, "digit auto-repeat while held", Caps, true, "eat", K1, true, "eat slot0", K1, true, "eat", K1, true, "eat", K1, false, "eat", Caps, false, "eat");
        Seq(m, "release caps before digit", Caps, true, "eat", K1, true, "eat slot0", Caps, false, "eat", K1, true, "eat", K1, false, "eat", K1, true, "pass", K1, false, "pass");
        Seq(m, "double press", Caps, true, "eat", K1, true, "eat slot0", K1, false, "eat", K1, true, "eat slot0", K1, false, "eat", Caps, false, "eat");
        Seq(m, "shift+caps+1 is not a hotkey", LShift, true, "pass", Caps, true, "eat", K1, true, "pass", K1, false, "pass", Caps, false, "eat", LShift, false, "pass");
        Seq(m, "caps then ctrl: no toggle", Caps, true, "eat", LCtrl, true, "pass", LCtrl, false, "pass", Caps, false, "eat");
        Seq(m, "altgr+caps+1", RAlt, true, "pass", Caps, true, "eat", K1, true, "pass", K1, false, "pass", Caps, false, "eat", RAlt, false, "pass");
        Seq(m, "win+caps+1", LWin, true, "pass", Caps, true, "eat", K1, true, "pass", K1, false, "pass", Caps, false, "eat", LWin, false, "pass");
        // Our own injected events are never touched and never change state.
        Expect(R(m.Process(Caps, true, true)) == "pass" && R(m.Process(Caps, false, true)) == "pass", "injected caps passes");
        Expect(R(m.Process(0x56, true, true)) == "pass", "injected V passes");
        Seq(m, "state clean after injected events", K1, true, "pass", K1, false, "pass");

        // Ctrl+Shift mode
        m = Machine(ModifierMode.CtrlShift, 1);
        Seq(m, "ctrl+shift+2", LCtrl, true, "pass", LShift, true, "pass", K2, true, "eat slot1", K2, false, "eat", LShift, false, "pass", LCtrl, false, "pass");
        Seq(m, "key-up after modifiers released still eaten", LCtrl, true, "pass", LShift, true, "pass", K2, true, "eat slot1",
            LShift, false, "pass", LCtrl, false, "pass", K2, false, "eat");
        Seq(m, "ctrl+2 alone", LCtrl, true, "pass", K2, true, "pass", K2, false, "pass", LCtrl, false, "pass");
        Seq(m, "ctrl+shift+alt+2", LCtrl, true, "pass", LShift, true, "pass", LAlt, true, "pass", K2, true, "pass", K2, false, "pass",
            LAlt, false, "pass", LShift, false, "pass", LCtrl, false, "pass");
        Seq(m, "caps is a normal key in this mode", Caps, true, "pass", Caps, false, "pass");
        Seq(m, "right ctrl + right shift", HotkeyStateMachine.VkRControl, true, "pass", HotkeyStateMachine.VkRShift, true, "pass", K2, true, "eat slot1",
            K2, false, "eat", HotkeyStateMachine.VkRShift, false, "pass", HotkeyStateMachine.VkRControl, false, "pass");

        // Ctrl+Alt mode: AltGr (right Alt, with its fake left Ctrl) must keep typing characters.
        m = Machine(ModifierMode.CtrlAlt, 1);
        Seq(m, "ctrl+alt+2", LCtrl, true, "pass", LAlt, true, "pass", K2, true, "eat slot1", K2, false, "eat", LAlt, false, "pass", LCtrl, false, "pass");
        Seq(m, "altgr+2 types", LCtrl, true, "pass", RAlt, true, "pass", K2, true, "pass", K2, false, "pass", RAlt, false, "pass", LCtrl, false, "pass");

        // Mode switch mid-press resets CapsLock tracking.
        m = Machine(ModifierMode.CapsLock, 0);
        m.Process(Caps, true, false);
        m.Configure(ModifierMode.CtrlShift, new bool[10]);
        Expect(R(m.Process(Caps, false, false)) == "pass", "after switching mode caps key-up passes");

        // Settings JSON
        var s = AppSettings.Defaults();
        s.Mode = ModifierMode.CtrlShift;
        s.Phrases[4] = "Quotes \" \\ / {}\r\nline 2 👋🏽 Olá ção\t";
        var json = s.ToJson();
        var back = AppSettings.FromJson(json);
        Expect(back.Mode == ModifierMode.CtrlShift, "mode round trip");
        Expect(back.Phrases[4] == s.Phrases[4] && back.Phrases[0] == "Good morning!", "phrases round trip");
        Expect(json.Contains("Olá ção"), "non-ASCII text stored readable, not escaped");
        Expect(back.EnabledSlots()[0] && !back.EnabledSlots()[3] && back.EnabledSlots()[4], "enabled slots");
        var shortJson = AppSettings.FromJson("{\"modifier\":\"weird\",\"phrases\":[\"a\",null,\"\\n\\nb\\n\"]}");
        Expect(shortJson.Mode == ModifierMode.CapsLock && shortJson.Phrases.Length == 10 && shortJson.Phrases[1] == "" && shortJson.Phrases[2] == "b",
            "short/invalid settings repaired");
        Expect(AppSettings.FromJson("{}").Phrases.Length == 10, "empty object repaired");
        bool threw = false;
        try { AppSettings.FromJson("{ broken"); } catch (Exception) { threw = true; }
        Expect(threw, "malformed JSON throws (caller keeps a backup)");

        // Text helpers
        Expect(PhraseText.Normalize("\r\n\nhi\r\nthere\n\r\n") == "hi\r\nthere", "normalize trims outer line breaks only");
        Expect(PhraseText.Normalize("  hi  ") == "  hi  ", "spaces kept");
        Expect(PhraseText.ToCrLf("a\nb\r\nc\rd") == "a\r\nb\r\nc\r\nd", "CRLF conversion");
        Expect(Modes.Parse("ctrlalt") == ModifierMode.CtrlAlt && Modes.Parse(null) == ModifierMode.CapsLock, "mode parse");

        // Interface texts
        Expect(AppSettings.Defaults().Phrases[0] == "Good morning!", "default phrase");
        Expect(Modes.Description(ModifierMode.CapsLock) == "CapsLock + digit (recommended)", "mode description");

        Console.WriteLine(failures == 0 ? "PASS " + passed + " checks" : "FAILED " + failures + " of " + (passed + failures));
        return failures == 0 ? 0 : 1;
    }
}
