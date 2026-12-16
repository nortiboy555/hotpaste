import Cocoa
import Carbon
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let configURL: URL
    private let hotkeys = HotkeyCenter()
    private let paster = Paster()
    private var statusItem: NSStatusItem!
    private var shownSymbol: String?

    private var snippets: [Snippet] = []
    private var issues: [String] = []
    private var loadError: String?
    private var lastConfigData: Data?
    private var configTimer: Timer?

    private var trusted = false
    private var tapRunning = false
    private var secureInput = false
    private lazy var settings = SettingsWindowController(configURL: configURL) { [weak self] in
        self?.reloadConfig(force: false)
    }
    private var trustTimer: Timer?

    init(configURL: URL) {
        self.configURL = configURL
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me }
        if !others.isEmpty {
            Log.write("another instance is running, quitting")
            NSApp.terminate(nil)
            return
        }

        ensureConfigExists()
        NSApp.mainMenu = SettingsWindowController.makeMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        reloadConfig(force: true)
        configTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.reloadConfig(force: false)
        }
        checkTrust(prompt: true)
        // The permission can be granted or revoked at any time; the hotkey tap follows it.
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.checkTrust(prompt: false)
        }
        Log.write("started, config \(configURL.path)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        paster.flushPendingRestore()
    }

    // MARK: - Config

    private func ensureConfigExists() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: configURL.path) else { return }
        do {
            try fm.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(ConfigLoader.defaultContents.utf8).write(to: configURL)
        } catch {
            Log.write("cannot create config: \(error)")
        }
    }

    /// Polled every second: cheap for a small file and catches both atomic and in-place saves.
    private func reloadConfig(force: Bool) {
        let data = try? Data(contentsOf: configURL)
        guard force || data != lastConfigData else { return }
        lastConfigData = data
        guard let data else {
            loadError = "file not found: \(configURL.path)"
            updateIcon()
            return
        }
        do {
            apply(try ConfigLoader.parse(data))
            loadError = nil
        } catch {
            // Keep the previously registered hotkeys working while the file is being edited.
            loadError = ConfigLoader.describe(error)
            Log.write("config error: \(loadError!)")
        }
        updateIcon()
    }

    private func apply(_ config: LoadedConfig) {
        snippets = config.snippets
        issues = config.issues.map(\.message)
        hotkeys.setBindings(snippets.map { snippet in
            (snippet.hotkey, { [weak self] in self?.trigger(snippet) })
        })
        Log.write("loaded \(snippets.count) snippet(s), \(issues.count) issue(s)")
        issues.forEach { Log.write("issue: \($0)") }
    }

    // MARK: - Inserting

    private func trigger(_ snippet: Snippet) {
        guard AXIsProcessTrusted() else {
            paster.copyOnly(snippet.text)
            NSSound.beep()
            checkTrust(prompt: true)
            return
        }
        // Password fields and "Secure Keyboard Entry" block synthetic keystrokes; a manual Cmd+V still works.
        if IsSecureEventInputEnabled() {
            Log.write("secure input is active, text left on the clipboard")
            paster.copyOnly(snippet.text)
            NSSound.beep()
            return
        }
        paster.insert(snippet.text, mode: snippet.mode)
    }

    @objc private func menuInsert(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, snippets.indices.contains(index) else { return }
        let snippet = snippets[index]
        // Let the menu close so the previously focused field receives the keystrokes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.trigger(snippet) }
    }

    // MARK: - Accessibility

    private func checkTrust(prompt: Bool) {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        let now = AXIsProcessTrustedWithOptions(options)
        let running = now && hotkeys.start()
        if now != trusted || running != tapRunning || trustTimer == nil {
            Log.write("accessibility trusted=\(now), hotkeys active=\(running)")
        }
        trusted = now
        tapRunning = running
        // While some app holds Secure Input, macOS hides all key presses from other apps.
        secureInput = IsSecureEventInputEnabled()
        updateIcon()
    }

    @objc private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    // MARK: - Menu

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let healthy = trusted && tapRunning && loadError == nil && issues.isEmpty
        let symbol = healthy ? "keyboard" : "exclamationmark.triangle"
        guard symbol != shownSymbol else { return } // called every 2 s by the trust timer
        shownSymbol = symbol
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "HotPaste")
        button.image?.isTemplate = true
        button.toolTip = healthy ? "HotPaste" : "HotPaste: needs attention"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        checkTrust(prompt: false) // the permission can be revoked at any time
        menu.removeAllItems()

        if !trusted {
            let item = NSMenuItem(title: "⚠ No Accessibility access: open System Settings…",
                                  action: #selector(openAccessibilitySettings), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            menu.addItem(disabled: "    hotkeys do not work without it")
        } else if !tapRunning {
            menu.addItem(disabled: "⚠ Could not start listening for hotkeys, restart HotPaste")
        } else if secureInput {
            menu.addItem(disabled: "⚠ Secure input is on (password field or Terminal): hotkeys paused")
        }
        if let loadError {
            menu.addItem(disabled: "⚠ snippets.json: \(loadError)")
        }
        issues.forEach { menu.addItem(disabled: "⚠ \($0)") }
        if !trusted || !tapRunning || secureInput || loadError != nil || !issues.isEmpty { menu.addItem(.separator()) }

        if snippets.isEmpty {
            menu.addItem(disabled: "No phrases")
        }
        // Tab stop aligns the labels into a column after the hotkey symbols.
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .left, location: 64)]
        let attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: style, .font: NSFont.menuFont(ofSize: 0)]
        for (index, snippet) in snippets.enumerated() {
            let mark = snippet.mode == .type ? "  (typed)" : ""
            let title = "\(snippet.hotkey.display)\t\(snippet.menuLabel)\(mark)"
            let item = NSMenuItem(title: title, action: #selector(menuInsert(_:)), keyEquivalent: "")
            item.attributedTitle = NSAttributedString(string: title, attributes: attributes)
            item.target = self
            item.representedObject = index
            item.toolTip = snippet.text
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let settingsItem = menu.addItem(action: "Settings…", #selector(openSettings), target: self)
        settingsItem.keyEquivalent = ","
        menu.addItem(.separator())
        let login = menu.addItem(action: "Start at login", #selector(toggleLoginItem), target: self)
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit HotPaste", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func openSettings() {
        settings.show()
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not change the login item"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}

private extension NSMenu {
    func addItem(disabled title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        addItem(item)
    }

    @discardableResult
    func addItem(action title: String, _ selector: Selector, target: AnyObject) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = target
        addItem(item)
        return item
    }
}

enum Log {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/HotPaste.log")
    private static let formatter = ISO8601DateFormatter()

    /// Events only (start, config, permission); never keys, phrases or clipboard content. Capped at 512 KB.
    static func write(_ message: String) {
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 512 * 1024 {
            try? FileManager.default.removeItem(at: url)
        }
        let line = "\(formatter.string(from: Date())) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
