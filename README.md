# HotPaste

Press a hotkey and your saved phrase appears in whatever text field has the cursor: browser, messenger, email, any web form. Ten phrases on the keys 1 … 0, for **macOS** and **Windows**.

[![build](https://github.com/nortiboy555/hotpaste/actions/workflows/build.yml/badge.svg)](https://github.com/nortiboy555/hotpaste/actions/workflows/build.yml)

|  | macOS | Windows |
|---|---|---|
| Hotkey | **fn + 1 … 0** | **CapsLock + 1 … 0** (or Ctrl+Shift / Ctrl+Alt) |
| App | menu-bar app | tray app, a single ~70 KB `HotPaste.exe` |
| Requires | macOS 13 or later | Windows 10 or 11 (.NET Framework 4.8 is built in) |
| Get it | [build from source](#macos) | [download from Releases](https://github.com/nortiboy555/hotpaste/releases) |
| Network access | none | none |

## Windows

### Install

1. Download `HotPaste-windows.zip` from [Releases](https://github.com/nortiboy555/hotpaste/releases) and unzip it.
2. Put `HotPaste.exe` in a permanent folder, for example `%LOCALAPPDATA%\Programs\HotPaste\`.
3. Run it. The exe is not signed with a publisher certificate yet, so Windows may show "Windows protected your PC". Click **More info → Run anyway**.
4. On first run the settings window opens. The "1" icon appears in the notification area next to the clock; it may be hidden under the ^ arrow.

Nothing is installed. Running `HotPaste.exe` again opens the settings of the copy that is already running. To quit, right-click the tray icon → **Exit HotPaste**.

### Use

- **Hold CapsLock and press a digit** to insert that phrase. A short CapsLock tap still toggles caps as usual.
- The settings window offers two alternatives:
  - **Ctrl+Shift + digit**: in Excel it replaces the Ctrl+Shift+1…6 number formats.
  - **Ctrl+Alt + digit**: not for layouts with AltGr (Portuguese, German, Polish…), where Ctrl+Alt+2 types `@`.
- **Settings**: double-click the tray icon. Every change is saved automatically. An empty row turns that key off. Enter adds a line break inside a phrase, Tab moves to the next row.
- **Start with Windows**: checkbox in the settings window or in the tray menu.

### Limitations

- Windows does not let a normal app type into apps that run **as administrator**. To paste there, run HotPaste as administrator too.
- Remote desktop and virtual machines depend on their own keyboard settings.
- Some antivirus products are wary of any app that watches the keyboard. What HotPaste reads is described under [Privacy and security](#privacy-and-security).

## macOS

### Install (build from source)

You need the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/nortiboy555/hotpaste.git && cd hotpaste && ./build.sh install
```

This builds `~/Applications/HotPaste.app` and starts it. A keyboard icon appears in the menu bar; the app has no Dock icon.

Grant access once: **System Settings → Privacy & Security → Accessibility → HotPaste**. macOS does not let apps see hotkeys or type into other windows without it. If you have an Apple Development certificate, `build.sh` signs with it and the permission survives rebuilds; otherwise the app is signed ad hoc and the permission has to be granted again after each rebuild.

### Use

- **fn (Globe) + digit** inserts that phrase.
  - fn works on MacBooks and Apple keyboards.
  - Third-party keyboards handle fn inside the keyboard, so macOS never sees it. Use `ctrl+alt+digit` there, set in the settings file (see below).
- **Menu bar icon → Settings…** (⌘,) has ten rows, **fn 1 … fn 0**.
  - Changes apply at once; there is nothing to save.
  - An empty row turns that key off.
  - Enter adds a line break inside a phrase; Tab moves to the next row.
- **Start at login**: menu item **Start at login**, or `~/Applications/HotPaste.app/Contents/MacOS/HotPaste --login-item on`.
- Clicking a phrase in the menu inserts it into the field that had the cursor.

### Settings file (advanced)

The **Settings file…** button in the settings window opens `~/Library/Application Support/HotPaste/snippets.json`. It is JSON5 (comments and trailing commas allowed) and is reloaded as soon as you save it.

```json5
{
  snippets: [
    { hotkey: "fn+1", text: "Good morning!" },
    { hotkey: "fn+3", text: "Best regards,\nJohn Smith" },
    { hotkey: "ctrl+alt+5", text: "John\tSmith\tjohn@example.com", mode: "type", title: "Fill a form" },
  ],
}
```

| Field | Meaning |
|---|---|
| `hotkey` | Modifiers `fn`, `cmd`, `ctrl`, `alt` (= `option`), `shift` plus one key: `a`–`z`, `0`–`9`, `f1`–`f20`, `space`, `tab`, `return`, `esc`, arrows, `- = [ ] ; ' , . / \`. Keys are physical, so `fn+1` works in every keyboard layout. |
| `text` | What to insert. `\n` is a new line, `\t` a tab. |
| `mode` | `paste` (default) inserts via the clipboard. `type` types character by character, for fields that block pasting; there `\t` presses Tab (next field) and `\n` presses Enter. Typing stops if you switch to another app. |
| `title` | Optional label in the menu. |

Mistakes in the file (unknown key, duplicate hotkey) show up in the menu with a ⚠; valid hotkeys keep working. Avoid `shift+1` (you could no longer type `!`) and `alt+digit` (on some keyboard layouts these type characters such as `@ # $`).

### Limitations

- Password fields and Terminal's "Secure Keyboard Entry" stop macOS from passing key presses to other apps, so hotkeys do not work there. The menu shows a warning while this is active.

## How the text is inserted

The phrase is put on the clipboard, HotPaste presses ⌘V / Ctrl+V, then puts your previous clipboard back as soon as the target app has read the phrase (no earlier than 0.5 s, no later than 3 s). Specifically:

- **Your clipboard comes back intact**: text, images, files, every format.
- **Copied passwords are left alone**: if the clipboard holds a password from a password manager, HotPaste does not even copy it and does not put it back.
- **The phrase stays out of clipboard history**: it is marked so that clipboard managers, Windows clipboard history (Win+V), cloud clipboard and Apple's Universal Clipboard skip it.

## Privacy and security

- **No network.** There is no network code. On Windows the exe references no network library; on macOS no networking framework is linked. Neither contains any web address.
- **Keyboard.** HotPaste has to see key presses to catch its hotkey. For each press it checks only the key code and modifiers. Nothing is stored or logged, and the code cannot turn key presses into characters.
- **Clipboard.** Read only at the moment of inserting, to restore it afterwards. It is kept in memory until then (at most 3 seconds) and never written to disk.
- **Other apps.** HotPaste does not read the content or interface of other apps and does not track which app is in front.
- **Files.** Your phrases and a small log of service events (start, settings loaded, permission state), capped at 512 KB. The log never contains key presses, phrase text, clipboard content or when you inserted something.
  - macOS: `~/Library/Application Support/HotPaste/snippets.json`, `~/Library/Logs/HotPaste.log`
  - Windows: `%LOCALAPPDATA%\HotPaste\settings.json`, `%LOCALAPPDATA%\HotPaste\HotPaste.log` (the local profile folder, never copied to a domain server)
- **Windows registry**: only the autostart entry `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\HotPaste`, and only if you turn autostart on.
- **Privileges.** No administrator rights. On macOS the app runs with the hardened runtime, so no foreign code can be injected into it to borrow its Accessibility permission.
- **Settings file.** Like any of your files, it can be changed by a program running under your account.

## Verify it yourself

You do not have to take the above on trust:

1. **The release exe was built here, from this code.** Every release is built by GitHub Actions, and GitHub signs a provenance attestation for it:
   ```bash
   gh attestation verify HotPaste.exe --repo nortiboy555/hotpaste
   ```
2. **Reproducible build.** The same sources built with the same .NET SDK version (stated in each release) give a byte-identical `HotPaste.exe`:
   ```bash
   cd windows && dotnet build HotPaste.csproj -c Release
   ```
   Then compare the SHA-256 of `bin/Release/net48/HotPaste.exe` with the release.
3. **Privacy audit of the built programs.** `audit/audit.sh` inspects the binaries, not just the sources. It lists:
   - what they link and import;
   - every native function the exe calls;
   - every web address they contain;
   - whether the running app has network connections.

   It fails on any networking, process-launching or code-loading API. CI runs it on every commit; see the [build logs](https://github.com/nortiboy555/hotpaste/actions/workflows/build.yml).
4. **Check the running app has no connections:**
   - Windows (PowerShell):
     ```powershell
     Get-NetTCPConnection -OwningProcess (Get-Process HotPaste).Id -ErrorAction SilentlyContinue
     ```
   - macOS:
     ```bash
     lsof -nP -a -p $(pgrep -x HotPaste) -i
     ```

   Empty output means no connections.
5. **Block it at the OS level.** HotPaste never needs the network, so you can forbid it outright. It keeps working, and nothing can leave even in theory. Windows, PowerShell as administrator:
   ```powershell
   New-NetFirewallRule -DisplayName "HotPaste: no network" -Direction Outbound -Program "$env:LOCALAPPDATA\Programs\HotPaste\HotPaste.exe" -Action Block
   ```

## Development

| | macOS | Windows |
|---|---|---|
| Sources | `Sources/*.swift` | `windows/src/*.cs` |
| Unit tests | `./test.sh` | `dotnet run --project windows/tests/CoreTests.csproj` (runs on any OS) |
| Build | `./build.sh` (or `./build.sh install`) | `windows/build.sh`: tests, exe and zip; builds on macOS and Linux too |
| End-to-end self-test | `./selftest.sh` | `HotPaste.exe --selftest` |
| Settings self-test | `HotPaste --selftest-settings` (offscreen, temp file) | part of `--selftest` |

- **macOS end-to-end self-test**: needs the Accessibility permission and takes keyboard focus for about 10 seconds, so do not type while it runs.
- **Windows end-to-end self-test**: runs in its own window for about 15 seconds.
- **Self-test safety**: both self-tests check before every key they inject that their own window still has focus, and restore your clipboard and CapsLock state or keyboard layout afterwards.
- **CI** (`.github/workflows/build.yml`) runs on every push:
  - unit tests and builds;
  - the privacy audit;
  - the Windows end-to-end self-test on a real Windows machine.

  A tag `v*` additionally publishes a release with a provenance attestation.

## License

[MIT](LICENSE)
