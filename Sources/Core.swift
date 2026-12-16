import Foundation

// Pure logic (no AppKit/Carbon) so it can be unit-tested with a plain swiftc build.

struct Modifiers: OptionSet, Hashable {
    let rawValue: Int
    static let control = Modifiers(rawValue: 1 << 0)
    static let option = Modifiers(rawValue: 1 << 1)
    static let shift = Modifiers(rawValue: 1 << 2)
    static let command = Modifiers(rawValue: 1 << 3)
    /// The fn / Globe key.
    static let function = Modifiers(rawValue: 1 << 4)

    /// Maps raw CGEventFlags bits of a key event.
    init(eventFlags: UInt64, fnImplicitKey: Bool) {
        var m: Modifiers = []
        if eventFlags & 0x40000 != 0 { m.insert(.control) }
        if eventFlags & 0x80000 != 0 { m.insert(.option) }
        if eventFlags & 0x20000 != 0 { m.insert(.shift) }
        if eventFlags & 0x100000 != 0 { m.insert(.command) }
        // F-keys and arrows always carry the fn flag, so for them it says nothing about the fn key.
        if eventFlags & 0x800000 != 0 && !fnImplicitKey { m.insert(.function) }
        self = m
    }

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Apple's canonical order: fn, Control, Option, Shift, Command.
    var symbols: String {
        var s = contains(.function) ? "fn " : ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

struct Key: Hashable {
    /// macOS virtual key code. It identifies the physical key, so hotkeys work in any keyboard layout.
    let code: UInt16
    let label: String
    /// Keys that produce a character; binding them without modifiers would make them untypeable.
    let isPrintable: Bool
    /// F-keys and navigation keys, whose events always carry the fn flag.
    var fnImplicit: Bool { !isPrintable && code != 53 }
}

struct Hotkey: Hashable {
    let modifiers: Modifiers
    let key: Key
    var display: String { modifiers.symbols + key.label }
}

enum HotkeyError: Error, Equatable, CustomStringConvertible {
    case empty
    case unknownToken(String)
    case missingKey
    case multipleKeys
    case needsModifier
    case fnWithSpecialKey

    var description: String {
        switch self {
        case .empty: return "empty combination"
        case .unknownToken(let t): return "unknown key or modifier \"\(t)\""
        case .missingKey: return "no main key (modifiers only)"
        case .multipleKeys: return "more than one main key"
        case .needsModifier: return "needs a modifier (fn/cmd/ctrl/alt/shift), otherwise the key could no longer type"
        case .fnWithSpecialKey: return "fn cannot be combined with F-keys and arrows"
        }
    }
}

enum HotkeyParser {
    static let modifierNames: [String: Modifiers] = [
        "ctrl": .control, "control": .control, "⌃": .control,
        "alt": .option, "opt": .option, "option": .option, "⌥": .option,
        "shift": .shift, "⇧": .shift,
        "cmd": .command, "command": .command, "⌘": .command,
        "fn": .function, "globe": .function, "🌐": .function,
    ]

    static let keyNames: [String: Key] = {
        var map: [String: Key] = [:]
        func add(_ names: [String], _ code: UInt16, _ label: String, printable: Bool) {
            for n in names { map[n] = Key(code: code, label: label, isPrintable: printable) }
        }
        let letters: [(String, UInt16)] = [
            ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8),
            ("v", 9), ("b", 11), ("q", 12), ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17),
            ("o", 31), ("u", 32), ("i", 34), ("p", 35), ("l", 37), ("j", 38), ("k", 40), ("n", 45), ("m", 46),
        ]
        for (l, c) in letters { add([l], c, l.uppercased(), printable: true) }
        let digits: [UInt16] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]
        for (d, c) in digits.enumerated() { add(["\(d)"], c, "\(d)", printable: true) }
        add(["-", "minus"], 27, "-", printable: true)
        add(["=", "equal"], 24, "=", printable: true)
        add(["[", "leftbracket"], 33, "[", printable: true)
        add(["]", "rightbracket"], 30, "]", printable: true)
        add([";", "semicolon"], 41, ";", printable: true)
        add(["'", "quote"], 39, "'", printable: true)
        add([",", "comma"], 43, ",", printable: true)
        add([".", "period"], 47, ".", printable: true)
        add(["/", "slash"], 44, "/", printable: true)
        add(["\\", "backslash"], 42, "\\", printable: true)
        add(["`", "grave"], 50, "`", printable: true)
        add(["space"], 49, "Space", printable: true)
        add(["tab"], 48, "⇥", printable: true)
        add(["return", "enter"], 36, "↩", printable: true)
        add(["delete", "backspace"], 51, "⌫", printable: true)
        add(["escape", "esc"], 53, "⎋", printable: false)
        add(["forwarddelete"], 117, "⌦", printable: false)
        add(["left"], 123, "←", printable: false)
        add(["right"], 124, "→", printable: false)
        add(["down"], 125, "↓", printable: false)
        add(["up"], 126, "↑", printable: false)
        add(["home"], 115, "↖", printable: false)
        add(["end"], 119, "↘", printable: false)
        add(["pageup"], 116, "⇞", printable: false)
        add(["pagedown"], 121, "⇟", printable: false)
        let fkeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
        for (i, c) in fkeys.enumerated() { add(["f\(i + 1)"], c, "F\(i + 1)", printable: false) }
        let keypad: [UInt16] = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
        for (d, c) in keypad.enumerated() { add(["keypad\(d)"], c, "Num\(d)", printable: true) }
        return map
    }()

    /// Parses strings like "fn+1", "shift+fn+1", "ctrl+alt+1", "cmd+shift+F5".
    static func parse(_ raw: String) throws -> Hotkey {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw HotkeyError.empty }
        var modifiers: Modifiers = []
        var key: Key?
        for part in trimmed.lowercased().split(separator: "+", omittingEmptySubsequences: false) {
            let token = part.trimmingCharacters(in: .whitespaces)
            if let m = modifierNames[token] {
                modifiers.insert(m)
            } else if let k = keyNames[token] {
                guard key == nil else { throw HotkeyError.multipleKeys }
                key = k
            } else {
                // An empty token comes from "ctrl++": the plus key must be written as "equal".
                throw HotkeyError.unknownToken(token.isEmpty ? "+" : token)
            }
        }
        guard let key else { throw HotkeyError.missingKey }
        if modifiers.isEmpty && key.isPrintable { throw HotkeyError.needsModifier }
        if modifiers.contains(.function) && key.fnImplicit { throw HotkeyError.fnWithSpecialKey }
        return Hotkey(modifiers: modifiers, key: key)
    }
}

enum InsertMode: String {
    case paste
    case type
}

struct Snippet {
    let hotkey: Hotkey
    let text: String
    let mode: InsertMode
    let title: String?

    /// Label shown in the menu: explicit title, otherwise the first line of the text, shortened.
    var menuLabel: String {
        if let title, !title.isEmpty { return title }
        return Snippet.preview(text)
    }

    static func preview(_ text: String, limit: Int = 40) -> String {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let first = lines.first.map(String.init) ?? ""
        let flat = first.replacingOccurrences(of: "\t", with: " ")
        if flat.count > limit { return String(flat.prefix(limit)) + "…" }
        return lines.count > 1 ? flat + " …" : flat
    }
}

struct ConfigIssue: Equatable {
    let message: String
}

struct LoadedConfig {
    let snippets: [Snippet]
    let issues: [ConfigIssue]
    static let empty = LoadedConfig(snippets: [], issues: [])
}

/// One snippet exactly as written in the file (before validation), so rewriting the file
/// from the settings window never drops entries it does not understand.
struct ConfigEntry: Codable, Equatable {
    var hotkey: String
    var text: String
    var mode: String?
    var title: String?
}

enum ConfigLoader {
    private struct RawFile: Codable {
        let snippets: [ConfigEntry]
    }

    /// Decodes the file (JSON5: comments and trailing commas allowed) without validating snippets.
    static func entries(from data: Data) throws -> [ConfigEntry] {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        return try decoder.decode(RawFile.self, from: data).snippets
    }

    /// Decodes and validates every snippet.
    /// Throws only when the file as a whole is unreadable; per-snippet problems become issues.
    static func parse(_ data: Data) throws -> LoadedConfig {
        validate(try entries(from: data))
    }

    static func validate(_ entries: [ConfigEntry]) -> LoadedConfig {
        var snippets: [Snippet] = []
        var issues: [ConfigIssue] = []
        var seen: [Hotkey: Int] = [:]
        for (index, raw) in entries.enumerated() {
            let number = index + 1
            let hotkey: Hotkey
            do {
                hotkey = try HotkeyParser.parse(raw.hotkey)
            } catch {
                issues.append(ConfigIssue(message: "#\(number) \"\(raw.hotkey)\": \(error)"))
                continue
            }
            let modeName = (raw.mode ?? "paste").lowercased()
            guard let mode = InsertMode(rawValue: modeName) else {
                issues.append(ConfigIssue(message: "#\(number) \(hotkey.display): " + "unknown mode \"\(raw.mode ?? "")\" (paste or type)"))
                continue
            }
            if raw.text.isEmpty {
                issues.append(ConfigIssue(message: "#\(number) \(hotkey.display): " + "empty text"))
                continue
            }
            if let first = seen[hotkey] {
                issues.append(ConfigIssue(message: "#\(number) \(hotkey.display): " + "already used by #\(first)"))
                continue
            }
            seen[hotkey] = number
            snippets.append(Snippet(hotkey: hotkey, text: raw.text, mode: mode, title: raw.title))
        }
        return LoadedConfig(snippets: snippets, issues: issues)
    }

    /// Human-readable reason why the whole file could not be loaded.
    static func describe(_ error: Error) -> String {
        guard let decoding = error as? DecodingError else { return error.localizedDescription }
        func path(_ codingPath: [CodingKey]) -> String {
            let parts = codingPath.map { key -> String in
                if let i = key.intValue { return "#\(i + 1)" }
                return key.stringValue
            }
            return parts.isEmpty ? "" : " (" + parts.joined(separator: " → ") + ")"
        }
        switch decoding {
        case .dataCorrupted(let ctx):
            let underlying = (ctx.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return "syntax error: " + (underlying ?? ctx.debugDescription)
        case .keyNotFound(let key, let ctx):
            return "missing field \"\(key.stringValue)\"" + path(ctx.codingPath)
        case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx):
            return "wrong value type" + path(ctx.codingPath)
        @unknown default:
            return String(describing: decoding)
        }
    }

    static var defaultEntries: [ConfigEntry] {
        [
            ConfigEntry(hotkey: "fn+1", text: "Good morning!"),
            ConfigEntry(hotkey: "fn+2", text: "Thanks, got it. I will reply today."),
            ConfigEntry(hotkey: "fn+3", text: "Best regards,\nFirst Last"),
        ]
    }

    static var defaultContents: String { ConfigWriter.serialize(defaultEntries) }
}

enum ConfigWriter {
    static let header = """
    // HotPaste: hotkey -> text in any input field.
    // Phrases for fn+1 ... fn+0 are easier to edit in the HotPaste menu -> Settings.
    // The file is reloaded automatically after saving.
    //
    // hotkey: modifiers fn (the fn/🌐 key), cmd, ctrl, alt (= option), shift + one key:
    //         a-z, 0-9, f1-f20, space, tab, return, esc, arrows left/right/up/down, - = [ ] ; ' , . / \\ `
    //         Keys are physical: fn+1 works in every keyboard layout.
    //         Examples: "fn+1", "shift+fn+1", "ctrl+alt+1".
    // text:   what to insert. \\n = new line, \\t = tab.
    // mode:   "paste" (default) inserts via the clipboard and restores its previous contents;
    //         "type" types character by character (for fields that block pasting): \\t = Tab (next field), \\n = Enter.
    // title:  optional label in the menu.
    //
    // Avoid "shift+1" (you could no longer type "!") and "alt+digit" (on some keyboard layouts these type characters such as @ # $).

    """


    /// Writes the entries as JSON5 with the explanatory header. Comments inside the old file are not kept.
    static func serialize(_ entries: [ConfigEntry]) -> String {
        var out = header + "{\n  snippets: [\n"
        for entry in entries {
            var fields = ["hotkey: \(literal(entry.hotkey))", "text: \(literal(entry.text))"]
            if let mode = entry.mode { fields.append("mode: \(literal(mode))") }
            if let title = entry.title { fields.append("title: \(literal(title))") }
            out += "    { " + fields.joined(separator: ", ") + " },\n"
        }
        return out + "  ],\n}\n"
    }

    /// A JSON string literal (valid JSON5) with all necessary escapes.
    static func literal(_ string: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try! encoder.encode(string), as: UTF8.self)
    }
}

/// The ten phrase slots fn+1 ... fn+0 edited in the settings window.
enum PhraseSlots {
    static let digits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

    static func hotkey(for digit: String) -> Hotkey {
        try! HotkeyParser.parse("fn+" + digit)
    }

    static func isSlot(_ entry: ConfigEntry) -> Bool {
        guard let hotkey = try? HotkeyParser.parse(entry.hotkey) else { return false }
        return digits.contains { self.hotkey(for: $0) == hotkey }
    }

    /// Text of the first entry bound to each fn+digit.
    static func phrases(in entries: [ConfigEntry]) -> [String: String] {
        var result: [String: String] = [:]
        for digit in digits {
            let target = hotkey(for: digit)
            result[digit] = entries.first { (try? HotkeyParser.parse($0.hotkey)) == target }?.text ?? ""
        }
        return result
    }

    /// Replaces the fn+digit phrases and keeps everything else (other hotkeys, modes, titles).
    /// An empty phrase removes its entry. Slots come first, in keyboard order, then the other entries.
    /// Leading/trailing line breaks are dropped: a stray Enter would send a chat message.
    static func apply(_ phrases: [String: String], to entries: [ConfigEntry]) -> [ConfigEntry] {
        var rest = entries
        var slots: [ConfigEntry] = []
        for digit in digits {
            let target = hotkey(for: digit)
            let existing = rest.firstIndex { (try? HotkeyParser.parse($0.hotkey)) == target }.map { rest.remove(at: $0) }
            let text = (phrases[digit] ?? "").trimmingCharacters(in: .newlines)
            guard !text.isEmpty else { continue }
            var entry = existing ?? ConfigEntry(hotkey: "fn+" + digit, text: text)
            entry.text = text
            slots.append(entry)
        }
        return slots + rest
    }
}

enum TypingUnit: Equatable {
    case text(String)
    case key(UInt16)
}

enum TypingPlan {
    static let returnKey: UInt16 = 36
    static let tabKey: UInt16 = 48

    /// One unit per grapheme. Newlines and tabs become real key presses so forms react to them.
    static func units(for text: String) -> [TypingUnit] {
        text.map { ch -> TypingUnit in
            if ch == "\t" { return .key(tabKey) }
            if ch.isNewline { return .key(returnKey) }
            return .text(String(ch))
        }
    }
}
