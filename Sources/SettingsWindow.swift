import Cocoa

/// Phrases window: one multi-line field per fn+1 ... fn+0.
/// Edits are written to the config file automatically; the app picks them up from there.
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTextViewDelegate {
    private static var hint: String { "Changes are saved automatically." }

    private let configURL: URL
    private let onSaved: () -> Void
    private var editors: [NSTextView] = [] // aligned with PhraseSlots.digits
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let extraLabel = NSTextField(wrappingLabelWithString: "")
    private var saveWork: DispatchWorkItem?
    private var dirty = false

    init(configURL: URL, onSaved: @escaping () -> Void) {
        self.configURL = configURL
        self.onSaved = onSaved
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "HotPaste: phrases"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildContent(in: window)
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    func show() {
        if !(window?.isVisible ?? false) {
            reload()
            window?.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if !(window?.firstResponder is NSTextView) { window?.makeFirstResponder(editors.first) }
    }

    // MARK: - Layout

    private func buildContent(in window: NSWindow) {
        let intro = NSTextField(wrappingLabelWithString:
            "Put the cursor in any input field and press fn and a digit: the phrase appears there. An empty row turns that hotkey off.\nEnter: line break inside a phrase. Tab: next row.")
        intro.textColor = .secondaryLabelColor
        intro.preferredMaxLayoutWidth = 500

        var rows: [[NSView]] = []
        for digit in PhraseSlots.digits {
            let label = NSTextField(labelWithString: "fn " + digit)
            label.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            let (scroll, editor) = makeEditor()
            editors.append(editor)
            rows.append([label, scroll])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .none
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .center }

        extraLabel.textColor = .secondaryLabelColor
        extraLabel.preferredMaxLayoutWidth = 500
        statusLabel.preferredMaxLayoutWidth = 360
        let fileButton = NSButton(title: "Settings file…", target: self, action: #selector(openFile))
        fileButton.toolTip = "Other key combinations and typing mode are set in the file"
        let footer = NSStackView(views: [statusLabel, NSView(), fileButton])
        footer.orientation = .horizontal
        footer.distribution = .fill
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [intro, grid, extraLabel, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.setHuggingPriority(.required, for: .vertical) // never stretch the rows apart
        footer.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        window.contentView = stack
    }

    private func fitWindowToContent() {
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        window.setContentSize(content.fittingSize)
    }

    private func makeEditor() -> (NSScrollView, NSTextView) {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: 440),
            scroll.heightAnchor.constraint(equalToConstant: 46),
        ])
        let editor = scroll.documentView as! NSTextView
        editor.font = .systemFont(ofSize: NSFont.systemFontSize)
        editor.isRichText = false
        editor.allowsUndo = true
        // The phrase must be stored exactly as typed.
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.textContainerInset = NSSize(width: 2, height: 4)
        editor.delegate = self
        return (scroll, editor)
    }

    // MARK: - Load / save

    /// Fills the fields from the file (internal for the self-test).
    func reload() {
        saveWork?.cancel()
        dirty = false
        var entries: [ConfigEntry] = []
        var problem: String?
        if let data = try? Data(contentsOf: configURL) {
            do {
                entries = try ConfigLoader.entries(from: data)
            } catch {
                problem = ConfigLoader.describe(error)
            }
        }
        let phrases = PhraseSlots.phrases(in: entries)
        for (editor, digit) in zip(editors, PhraseSlots.digits) {
            editor.string = phrases[digit] ?? ""
        }
        let others = entries.filter { !PhraseSlots.isSlot($0) }.count
        extraLabel.stringValue = others > 0 ? "Other key combinations in the settings file: \(others)." : ""
        extraLabel.isHidden = others == 0
        fitWindowToContent()
        if let problem {
            setStatus("The settings file has an error (\(problem)). Saving will overwrite it; a copy is kept next to it.", .systemOrange)
        } else {
            setStatus(Self.hint, .secondaryLabelColor)
        }
    }

    private func scheduleSave() {
        dirty = true
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func save() {
        saveWork?.cancel()
        saveWork = nil
        guard dirty else { return }
        let current = try? Data(contentsOf: configURL)
        var entries: [ConfigEntry] = []
        if let current {
            do {
                entries = try ConfigLoader.entries(from: current)
            } catch {
                // Never lose a hand-edited file that has a typo in it.
                let stamp = Int(Date().timeIntervalSince1970)
                let backup = configURL.deletingPathExtension().appendingPathExtension("broken-\(stamp).json")
                try? FileManager.default.copyItem(at: configURL, to: backup)
            }
        }
        var phrases: [String: String] = [:]
        for (editor, digit) in zip(editors, PhraseSlots.digits) { phrases[digit] = editor.string }
        let contents = Data(ConfigWriter.serialize(PhraseSlots.apply(phrases, to: entries)).utf8)
        dirty = false
        guard contents != current else { return }
        do {
            try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: configURL, options: .atomic)
            setStatus("Saved.", .secondaryLabelColor)
            onSaved()
        } catch {
            dirty = true
            setStatus("Could not save: \(error.localizedDescription)", .systemRed)
        }
    }

    private func setStatus(_ text: String, _ color: NSColor) {
        statusLabel.stringValue = text
        statusLabel.textColor = color
    }

    @objc private func openFile() {
        save()
        if NSWorkspace.shared.urlForApplication(toOpen: configURL) != nil {
            NSWorkspace.shared.open(configURL)
        } else {
            let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
            NSWorkspace.shared.open([configURL], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: - Delegates

    func textDidChange(_ notification: Notification) {
        scheduleSave()
    }

    /// Tab / Shift+Tab move between the rows instead of inserting a tab character.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let index = editors.firstIndex(of: textView) else { return false }
        let step: Int
        switch selector {
        case #selector(NSResponder.insertTab(_:)): step = 1
        case #selector(NSResponder.insertBacktab(_:)): step = -1
        default: return false
        }
        let next = editors[(index + step + editors.count) % editors.count]
        window?.makeFirstResponder(next)
        next.selectAll(nil)
        return true
    }

    func windowWillClose(_ notification: Notification) {
        save()
    }

    // MARK: - Main menu

    /// A menu-bar app has no main menu, so Cmd+C/V/X/A/Z would not work in text fields.
    static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z").keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}
