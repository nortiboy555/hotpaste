import Foundation

// Unit tests for Core.swift. Run: ./test.sh
var failures = 0
var passed = 0

func expect(_ condition: @autoclosure () throws -> Bool, _ name: String, line: Int = #line) {
    if (try? condition()) == true {
        passed += 1
    } else {
        failures += 1
        print("FAIL line \(line): \(name)")
    }
}

func parseError(_ s: String) -> HotkeyError? {
    do { _ = try HotkeyParser.parse(s); return nil } catch { return error as? HotkeyError }
}

// MARK: Hotkey parsing

do {
    let h = try HotkeyParser.parse("ctrl+alt+1")
    expect(h.key.code == 18 && h.modifiers == [.control, .option], "ctrl+alt+1")
    expect(h.display == "⌃⌥1", "display ⌃⌥1")

    let s = try HotkeyParser.parse("Shift+1")
    expect(s.modifiers == [.shift] && s.key.code == 18, "Shift+1 case-insensitive")
    expect(s.display == "⇧1", "display ⇧1")

    let all = try HotkeyParser.parse(" cmd + shift + option + control + F5 ")
    expect(all.modifiers == [.command, .shift, .option, .control] && all.key.code == 96, "spaces, all modifiers, F5")
    expect(all.display == "⌃⌥⇧⌘F5", "canonical modifier order")

    expect(try HotkeyParser.parse("f13").modifiers.isEmpty, "bare F-key allowed")
    expect(try HotkeyParser.parse("cmd+k").key.code == 40, "letter k")
    expect(try HotkeyParser.parse("opt+0").key.code == 29, "digit 0")
    expect(try HotkeyParser.parse("ctrl+9").key.code == 25, "digit 9")
    expect(try HotkeyParser.parse("ctrl+equal").key.code == 24, "equal by name")
    expect(try HotkeyParser.parse("ctrl+=").key.code == 24, "equal by symbol")
    expect(try HotkeyParser.parse("ctrl+\\").key.code == 42, "backslash")
    expect(try HotkeyParser.parse("⌃+⌥+space").key.code == 49, "symbol modifiers + space")
    expect(try HotkeyParser.parse("ctrl+keypad5").key.code == 87, "keypad 5")
    expect(try HotkeyParser.parse("cmd+alt+f20").key.code == 90, "F20")

    let fn = try HotkeyParser.parse("fn+1")
    expect(fn.modifiers == [.function] && fn.key.code == 18, "fn+1")
    expect(fn.display == "fn 1", "display fn 1")
    expect(try HotkeyParser.parse("Shift+Fn+1").display == "fn ⇧1", "shift+fn+1 display")
    expect(try HotkeyParser.parse("globe+a").modifiers == [.function], "globe alias")
    expect(try HotkeyParser.parse("fn+esc").key.code == 53, "fn+esc allowed")
} catch {
    failures += 1
    print("FAIL unexpected throw: \(error)")
}

expect(parseError("") == .empty, "empty")
expect(parseError("   ") == .empty, "whitespace only")
expect(parseError("ctrl+alt") == .missingKey, "modifiers only")
expect(parseError("ctrl+1+2") == .multipleKeys, "two keys")
expect(parseError("1") == .needsModifier, "bare digit rejected")
expect(parseError("a") == .needsModifier, "bare letter rejected")
expect(parseError("hyper+1") == .unknownToken("hyper"), "unknown modifier")
expect(parseError("ctrl+é") == .unknownToken("é"), "accented letter is not a key name")
expect(parseError("ctrl++") == .unknownToken("+"), "plus must be spelled 'equal'")
expect(parseError("ctrl+f21") == .unknownToken("f21"), "F21 does not exist")
expect(parseError("fn+f5") == .fnWithSpecialKey, "fn with F-key rejected")
expect(parseError("fn+left") == .fnWithSpecialKey, "fn with arrow rejected")
expect(parseError("fn") == .missingKey, "fn alone")

// MARK: Event flags -> modifiers (raw CGEventFlags bits)

let shiftBit: UInt64 = 0x20000, ctrlBit: UInt64 = 0x40000, altBit: UInt64 = 0x80000
let cmdBit: UInt64 = 0x100000, fnBit: UInt64 = 0x800000, capsBit: UInt64 = 0x10000, nonCoalesced: UInt64 = 0x100
expect(Modifiers(eventFlags: fnBit | nonCoalesced, fnImplicitKey: false) == [.function], "fn flag on a digit")
expect(Modifiers(eventFlags: fnBit | shiftBit, fnImplicitKey: false) == [.function, .shift], "fn+shift")
expect(Modifiers(eventFlags: fnBit, fnImplicitKey: true) == [], "fn flag ignored on F-keys/arrows")
expect(Modifiers(eventFlags: ctrlBit | altBit | cmdBit | capsBit, fnImplicitKey: false) == [.control, .option, .command],
       "caps lock ignored")
expect(Modifiers(eventFlags: 0, fnImplicitKey: false) == [], "no flags")
// Matching is exact: fn+1 must not fire for fn+shift+1 and vice versa.
expect(Modifiers(eventFlags: fnBit | shiftBit, fnImplicitKey: false) != (try! HotkeyParser.parse("fn+1")).modifiers, "exact match")

// All key codes must be unique per physical key (aliases share one).
let byCode = Dictionary(grouping: HotkeyParser.keyNames.values, by: \.code)
expect(byCode.values.allSatisfy { Set($0.map(\.label)).count == 1 }, "one label per key code")

// MARK: Config

let sample = """
// comment line
{
  snippets: [
    { hotkey: "ctrl+alt+1", text: "Hello" },          // trailing comment
    { hotkey: "ctrl+alt+2", text: "Line1\\nLine2", mode: "TYPE", title: "Two lines" },
    { hotkey: "ctrl+alt+1", text: "dup" },
    { hotkey: "ctrl+wat", text: "bad" },
    { hotkey: "ctrl+alt+3", text: "x", mode: "fax" },
    { hotkey: "ctrl+alt+4", text: "" },
  ],
}
"""
do {
    let cfg = try ConfigLoader.parse(Data(sample.utf8))
    expect(cfg.snippets.count == 2, "two valid snippets")
    expect(cfg.snippets[0].mode == .paste && cfg.snippets[0].text == "Hello", "default mode paste")
    expect(cfg.snippets[1].mode == .type && cfg.snippets[1].text == "Line1\nLine2", "mode case-insensitive, \\n decoded")
    expect(cfg.snippets[1].menuLabel == "Two lines", "title used as label")
    expect(cfg.issues.count == 4, "four issues, got \(cfg.issues.map(\.message))")
    expect(cfg.issues[0].message.contains("already used by #1"), "duplicate reported")
    expect(cfg.issues[1].message.contains("unknown key or modifier \"wat\""), "bad hotkey reported")
    expect(cfg.issues[2].message.contains("fax"), "bad mode reported")
    expect(cfg.issues[3].message.contains("empty text"), "empty text reported")
} catch {
    failures += 1
    print("FAIL sample config threw: \(error)")
}

do {
    let cfg = try ConfigLoader.parse(Data(ConfigLoader.defaultContents.utf8))
    expect(cfg.issues.isEmpty, "default config has no issues: \(cfg.issues)")
    expect(cfg.snippets.count == 3, "default config has 3 snippets")
    expect(cfg.snippets[2].text == "Best regards,\nFirst Last", "default newline escape")
    expect(cfg.snippets.map(\.hotkey.display) == ["fn 1", "fn 2", "fn 3"], "default hotkeys are fn+1...3")
} catch {
    failures += 1
    print("FAIL default config threw: \(ConfigLoader.describe(error))")
}

func loadError(_ json: String) -> String? {
    do { _ = try ConfigLoader.parse(Data(json.utf8)); return nil } catch { return ConfigLoader.describe(error) }
}
expect(loadError("{ snippets: [ { hotkey: \"ctrl+1\" ")?.hasPrefix("syntax error") == true, "syntax error described")
expect(loadError("{ snippets: [ { hotkey: \"ctrl+1\" } ] }") == "missing field \"text\" (snippets → #1)", "missing field described: \(loadError("{ snippets: [ { hotkey: \"ctrl+1\" } ] }") ?? "nil")")
expect(loadError("{ snippets: [ { hotkey: 1, text: \"a\" } ] }")?.hasPrefix("wrong value type") == true, "type mismatch described")
expect(loadError("{}") == "missing field \"snippets\"", "missing snippets described")
expect(loadError("{ snippets: [] }") == nil, "empty list is fine")

// MARK: Writer round trip

let tricky = [
    ConfigEntry(hotkey: "fn+1", text: "Quotes \" and \\ slash, // not a comment, /* and */\nsecond line\ttab 👋🏽 ção"),
    ConfigEntry(hotkey: "ctrl+alt+5", text: "x", mode: "type", title: "Title «with guillemets»"),
    ConfigEntry(hotkey: "zz", text: "a broken hotkey is kept as written"),
]
let written = ConfigWriter.serialize(tricky)
expect(try ConfigLoader.entries(from: Data(written.utf8)) == tricky, "serialize -> parse round trip")
expect(written.hasPrefix("// HotPaste"), "header kept")
expect(!written.contains("\\/"), "slashes not escaped")
expect(try ConfigLoader.parse(Data(ConfigLoader.defaultContents.utf8)).snippets.count == 3, "default contents valid")

// MARK: Phrase slots

let existing = [
    ConfigEntry(hotkey: "ctrl+alt+5", text: "other"),
    ConfigEntry(hotkey: "Fn+2", text: "old two", mode: "type", title: "T"),
    ConfigEntry(hotkey: "fn+3", text: "three"),
    ConfigEntry(hotkey: "bad", text: "keep me"),
]
let slotsIn = PhraseSlots.phrases(in: existing)
expect(slotsIn["2"] == "old two" && slotsIn["3"] == "three" && slotsIn["1"] == "" && slotsIn.count == 10, "phrases read by parsed hotkey")
expect(PhraseSlots.isSlot(existing[1]) && !PhraseSlots.isSlot(existing[0]) && !PhraseSlots.isSlot(existing[3]), "isSlot")

var edited = Dictionary(uniqueKeysWithValues: PhraseSlots.digits.map { ($0, slotsIn[$0]!) })
edited["1"] = "\nnew one\n"   // stray line breaks trimmed
edited["2"] = "new two"
edited["3"] = ""              // cleared -> removed
edited["0"] = "zero"
let applied = PhraseSlots.apply(edited, to: existing)
expect(applied == [
    ConfigEntry(hotkey: "fn+1", text: "new one"),
    ConfigEntry(hotkey: "Fn+2", text: "new two", mode: "type", title: "T"),
    ConfigEntry(hotkey: "fn+0", text: "zero"),
    ConfigEntry(hotkey: "ctrl+alt+5", text: "other"),
    ConfigEntry(hotkey: "bad", text: "keep me"),
], "apply: add, update (mode/title kept), remove, order, others kept; got \(applied)")
expect(PhraseSlots.apply(PhraseSlots.phrases(in: existing), to: existing).count == existing.count, "no-op apply keeps all entries")
expect(PhraseSlots.hotkey(for: "0").key.code == 29, "fn+0 is the 0 key")

// MARK: Menu preview

expect(Snippet.preview("short") == "short", "preview short")
expect(Snippet.preview("a\nb") == "a …", "preview multi-line")
expect(Snippet.preview("a\tb") == "a b", "preview tab flattened")
expect(Snippet.preview(String(repeating: "x", count: 50)) == String(repeating: "x", count: 40) + "…", "preview truncated")

// MARK: Typing plan

let units = TypingPlan.units(for: "É👋🏽\tz\r\nq\n")
expect(units == [.text("É"), .text("👋🏽"), .key(48), .text("z"), .key(36), .text("q"), .key(36)],
       "typing units: graphemes, tab, CRLF as one return; got \(units)")
expect(TypingPlan.units(for: "").isEmpty, "empty typing plan")

// MARK: Interface texts

expect(HotkeyError.needsModifier.description.hasPrefix("needs a modifier"), "error text")
expect(ConfigLoader.defaultEntries[0].text == "Good morning!", "default phrase")
expect(ConfigWriter.serialize(ConfigLoader.defaultEntries).hasPrefix("// HotPaste: hotkey -> text"), "file header")
let duplicate = try? ConfigLoader.parse(Data(#"{ snippets: [ { hotkey: "fn+1", text: "a" }, { hotkey: "fn+1", text: "b" } ] }"#.utf8))
expect(duplicate?.issues.first?.message == "#2 fn 1: already used by #1", "issue text: \(duplicate?.issues.first?.message ?? "nil")")

print(failures == 0 ? "PASS \(passed) checks" : "FAILED \(failures) of \(passed + failures) checks")
exit(failures == 0 ? 0 : 1)
