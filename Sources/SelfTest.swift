import Cocoa
import Carbon

/// End-to-end checks that need the Accessibility permission, so they run inside the signed app
/// (see selftest.sh). Everything happens in the test's own window: the hotkey is posted as a
/// synthetic key press, goes through the same event tap as a real one, and the result is read
/// back from the window. The user's clipboard and keyboard layout are restored at the end.
final class SelfTest: NSObject, NSApplicationDelegate {
    enum Scenario {
        case local
        /// Settings window load/save against a temporary file; posts no keys, shows nothing.
        case settings
    }

    static let pasteText = "Olá, mundo! 👋 «ção» naïve\nsecond line"
    static let typeText = "Typed: café 🙂 ok\tTab\nNew line"
    private static let sentinel = "ORIGINAL-CLIPBOARD-\(UUID().uuidString)"
    private static let customType = NSPasteboard.PasteboardType("co.fiz.hotpaste.selftest")
    private static let customData = Data([0x00, 0xFF, 0x10, 0x42])

    private let scenario: Scenario
    private let hotkeys = HotkeyCenter()
    private let paster = Paster()
    private var fired: [InsertMode] = []
    private var failures = 0
    private var window: NSWindow?
    private var textView: NSTextView!

    // Combinations nobody uses, with all modifiers, so a press that escapes the tap does nothing.
    private let pasteKey = try! HotkeyParser.parse("fn+ctrl+alt+shift+cmd+9")
    private let typeKey = try! HotkeyParser.parse("ctrl+alt+shift+cmd+f19")

    init(_ scenario: Scenario) {
        self.scenario = scenario
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if case .settings = scenario {
            Task { @MainActor in
                await runSettings()
                out(failures == 0 ? "RESULT PASS" : "RESULT FAIL (\(failures))")
                exit(failures == 0 ? 0 : 1)
            }
            return
        }
        guard AXIsProcessTrusted() else {
            out("FAIL accessibility permission is not granted to \(Bundle.main.bundlePath)")
            exit(2)
        }
        Task { @MainActor in
            switch scenario {
            case .local:
                do {
                    try await runLocal()
                } catch {
                    check("test window kept focus (stopped so no key goes to another app)", false)
                }
            case .settings: break
            }
            out(failures == 0 ? "RESULT PASS" : "RESULT FAIL (\(failures))")
            exit(failures == 0 ? 0 : 1)
        }
    }

    // MARK: - Own window

    @MainActor private func runLocal() async throws {
        let userClipboard = Paster.snapshot(NSPasteboard.general)
        let userLayout = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        defer {
            TISSelectInputSource(userLayout)
            NSPasteboard.general.clearContents()
            if !userClipboard.isEmpty { NSPasteboard.general.writeObjects(userClipboard) }
            window?.close()
        }

        hotkeys.setBindings([
            (pasteKey, { [unowned self] in fired.append(.paste); paster.insert(Self.pasteText, mode: .paste) }),
            (typeKey, { [unowned self] in fired.append(.type); paster.insert(Self.typeText, mode: .type) }),
        ])
        check("event tap created", hotkeys.start())

        let scroll = NSTextView.scrollableTextView()
        textView = (scroll.documentView as! NSTextView)
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 220),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "HotPaste self-test"
        window.contentView = scroll
        window.center()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        let focused = await waitUntil(3) { NSApp.isActive && window.isKeyWindow }
        check("test window is key", focused, detail: "active=\(NSApp.isActive)")
        guard focused else { return } // never post keys into another app

        // 1. Paste via an fn hotkey + clipboard restore with a non-string type.
        setSentinelClipboard()
        try await insertAndExpect(pasteKey, expected: Self.pasteText, name: "paste via fn hotkey")
        check("hotkey handler fired", fired.contains(.paste), detail: "fired=\(fired)")
        await sleep(Paster.minRestoreDelay + 0.3)
        check("clipboard restored (string + custom binary type)", sentinelIntact())

        // 2. Type mode (no clipboard involved).
        try await insertAndExpect(typeKey, expected: Self.typeText, name: "type mode via hotkey", timeout: 6)
        check("clipboard untouched by type mode", sentinelIntact())

        // 3. Two presses in quick succession must not leave the snippet on the clipboard.
        textView.string = ""
        try postHotkey(pasteKey)
        await sleep(0.12)
        try postHotkey(pasteKey)
        let doubled = await waitUntil(3) { self.textView.string == Self.pasteText + Self.pasteText }
        check("double press pastes twice", doubled, detail: textView.string.debugDescription)
        await sleep(Paster.minRestoreDelay + 0.3)
        check("clipboard restored after double press", sentinelIntact())

        // 4. Empty clipboard stays empty.
        NSPasteboard.general.clearContents()
        try await insertAndExpect(pasteKey, expected: Self.pasteText, name: "paste with empty clipboard")
        await sleep(Paster.minRestoreDelay + 0.3)
        let types = NSPasteboard.general.pasteboardItems?.flatMap(\.types) ?? []
        check("empty clipboard restored as empty", types.isEmpty, detail: "\(types)")

        // 5. A press without the hotkey's modifiers is not swallowed.
        textView.string = ""
        try ensureFocus()
        Paster.postKey(pasteKey.key.code, flags: [], source: CGEventSource(stateID: .hidSystemState))
        let plain = await waitUntil(2) { self.textView.string == "9" }
        check("plain 9 still types 9", plain, detail: textView.string.debugDescription)

        // 6. Same with a non-Latin keyboard layout selected (Cmd+V and the hotkey are matched by key code).
        if let nonLatin = Self.nonLatinInputSource() {
            TISSelectInputSource(nonLatin)
            await sleep(0.5)
            setSentinelClipboard()
            try await insertAndExpect(pasteKey, expected: Self.pasteText, name: "paste with a non-Latin layout")
            try await insertAndExpect(typeKey, expected: Self.typeText, name: "type with a non-Latin layout", timeout: 6)
            await sleep(Paster.minRestoreDelay)
            check("clipboard restored (non-Latin layout)", sentinelIntact())
        } else {
            out("SKIP no non-Latin keyboard layout enabled")
        }
    }

    @MainActor private func insertAndExpect(_ hotkey: Hotkey, expected: String, name: String, timeout: TimeInterval = 3) async throws {
        textView.string = ""
        try postHotkey(hotkey)
        let ok = await waitUntil(timeout) { self.textView.string == expected }
        check(name, ok, detail: "got \(textView.string.debugDescription)")
    }

    // MARK: - Settings window

    @MainActor private func runSettings() async {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("hotpaste-settings-\(UUID().uuidString)")
        let url = dir.appendingPathComponent("snippets.json")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        func write(_ s: String) { try? Data(s.utf8).write(to: url) }
        func entries() -> [ConfigEntry] { (try? ConfigLoader.entries(from: Data(contentsOf: url))) ?? [] }
        func entry(_ hotkey: String) -> ConfigEntry? { entries().first { $0.hotkey == hotkey } }

        write(#"{ snippets: [ { hotkey: "fn+1", text: "one", mode: "type", title: "T" }, { hotkey: "ctrl+alt+5", text: "other" } ] }"#)
        var saves = 0
        let controller = SettingsWindowController(configURL: url) { saves += 1 }
        controller.reload()
        let editors = Self.textViews(in: controller.window!.contentView!)
        check("ten editors in keyboard order", editors.count == 10 && editors[0].string == "one", detail: "\(editors.map(\.string))")
        guard editors.count == 10 else { return }

        // Typing goes through the same path as the keyboard (shouldChangeText / didChangeText).
        editors[4].insertText("five\nlines", replacementRange: NSRange(location: 0, length: 0))
        editors[0].insertText("one updated", replacementRange: NSRange(location: 0, length: editors[0].string.utf16.count))
        _ = await waitUntil(3) { saves > 0 }
        check("autosave after typing", saves == 1, detail: "saves=\(saves)")
        check("fn+1 updated, mode/title kept", entry("fn+1") == ConfigEntry(hotkey: "fn+1", text: "one updated", mode: "type", title: "T"),
              detail: "\(entries())")
        check("fn+5 added with line break", entry("fn+5")?.text == "five\nlines")
        check("other hotkey kept", entry("ctrl+alt+5")?.text == "other")
        check("file is valid for the app", (try? ConfigLoader.parse(Data(contentsOf: url)))?.issues.isEmpty == true)

        editors[0].insertText("", replacementRange: NSRange(location: 0, length: editors[0].string.utf16.count))
        _ = await waitUntil(3) { saves > 1 }
        check("cleared phrase removes fn+1", entry("fn+1") == nil, detail: "\(entries())")

        // Tab moves to the next row instead of inserting a tab character.
        check("Tab is handled as navigation", controller.textView(editors[1], doCommandBy: #selector(NSResponder.insertTab(_:))))
        check("no tab character inserted", !editors[1].string.contains("\t"))

        // Closing the window saves at once, without waiting for the debounce.
        editors[2].insertText("three", replacementRange: NSRange(location: 0, length: 0))
        controller.window?.close()
        check("close saves pending edit", entry("fn+3")?.text == "three", detail: "\(entries())")

        // A file with a syntax error is backed up, never silently lost.
        write("{ snippets: [ { hotkey: \"fn+1\", text: \"x\" ")
        controller.reload()
        editors[6].insertText("seven", replacementRange: NSRange(location: 0, length: 0))
        _ = await waitUntil(3) { self.fileExistsWithPrefix("snippets.broken-", in: dir) }
        _ = await waitUntil(2) { entry("fn+7") != nil }
        check("broken file backed up", fileExistsWithPrefix("snippets.broken-", in: dir))
        check("new file written after backup", entry("fn+7")?.text == "seven", detail: "\(entries())")
    }

    private func fileExistsWithPrefix(_ prefix: String, in dir: URL) -> Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).contains { $0.hasPrefix(prefix) }
    }

    private static func textViews(in view: NSView) -> [NSTextView] {
        if let textView = view as? NSTextView { return [textView] }
        return view.subviews.flatMap { textViews(in: $0) }
    }

    // MARK: - Helpers

    /// Posted from an unmarked source, exactly like a key press from the keyboard.
    private struct FocusLost: Error {}

    /// Checked before every posted key: if the user switched apps, stop instead of typing there.
    private func ensureFocus() throws {
        guard NSApp.isActive, window?.isKeyWindow == true else { throw FocusLost() }
    }

    private func postHotkey(_ hotkey: Hotkey) throws {
        try ensureFocus()
        var flags: CGEventFlags = []
        if hotkey.modifiers.contains(.control) { flags.insert(.maskControl) }
        if hotkey.modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if hotkey.modifiers.contains(.shift) { flags.insert(.maskShift) }
        if hotkey.modifiers.contains(.command) { flags.insert(.maskCommand) }
        if hotkey.modifiers.contains(.function) { flags.insert(.maskSecondaryFn) }
        Paster.postKey(hotkey.key.code, flags: flags, source: CGEventSource(stateID: .hidSystemState))
    }

    private func setSentinelClipboard() {
        let item = NSPasteboardItem()
        item.setString(Self.sentinel, forType: .string)
        item.setData(Self.customData, forType: Self.customType)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    private func sentinelIntact() -> Bool {
        let pb = NSPasteboard.general
        return pb.string(forType: .string) == Self.sentinel && pb.data(forType: Self.customType) == Self.customData
    }

    /// Any enabled keyboard layout that does not type Latin letters (Greek, Arabic, Hebrew, ...).
    private static func nonLatinInputSource() -> TISInputSource? {
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                      kTISPropertyInputSourceIsSelectCapable as String: true,
                      kTISPropertyInputSourceIsASCIICapable as String: false] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else { return nil }
        return list.first
    }

    @MainActor private func waitUntil(_ timeout: TimeInterval, _ condition: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            await sleep(0.05)
        }
        return condition()
    }

    private func sleep(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func check(_ name: String, _ ok: Bool, detail: String = "") {
        if !ok { failures += 1 }
        out("\(ok ? "PASS" : "FAIL") \(name)\(ok || detail.isEmpty ? "" : ": \(detail)")")
    }

    private func out(_ line: String) {
        print(line)
        fflush(stdout)
    }
}
