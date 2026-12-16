# HotPaste for Windows

Hold **CapsLock** and press a digit: your saved phrase appears in the text field that has the cursor, in any app (browser, messenger, email, web forms). Ten phrases on the keys 1 … 0.

A single `HotPaste.exe` (~70 KB). Nothing to install: it uses .NET Framework 4.8, which is built into Windows 10 and 11. Source code, privacy audit and build logs: https://github.com/nortiboy555/hotpaste

## Start

1. Put `HotPaste.exe` in a permanent folder, for example `%LOCALAPPDATA%\Programs\HotPaste\`.
2. Run it. The file is not signed with a publisher certificate yet, so Windows may show "Windows protected your PC". Click **More info → Run anyway**.
3. On first run the settings window opens. The "1" icon appears in the notification area next to the clock; it may be hidden under the ^ arrow.

Running `HotPaste.exe` again opens the settings of the running copy. To quit: right-click the icon → **Exit HotPaste**.

## Use

- **CapsLock + 1 … 0** inserts a phrase. A short CapsLock tap still toggles caps.
- Alternatives in the settings window:
  - **Ctrl+Shift + digit**: in Excel it replaces the Ctrl+Shift+1…6 number formats.
  - **Ctrl+Alt + digit**: not for AltGr layouts (Portuguese, German, Polish…), where Ctrl+Alt+2 types `@`.
- **Settings**: double-click the icon. Changes are saved automatically. An empty row turns that key off. Enter adds a line break inside a phrase, Tab moves to the next row.
- **Start with Windows**: checkbox in the settings window or in the icon menu.

How it inserts: the phrase goes to the clipboard, HotPaste presses Ctrl+V, then your previous clipboard comes back. A password copied from a password manager is not even copied by HotPaste and not put back. The phrase is kept out of clipboard history (Win+V) and cloud clipboard.

## Limitations

- **Apps running as administrator**: Windows does not let a normal app type into them. Run HotPaste as administrator too if you need to paste there.
- **Remote desktop and virtual machines** depend on their own keyboard settings.
- **Antivirus**: some products are wary of any app that watches the keyboard. What HotPaste reads is described below.

## Privacy

- **No network.** There is no network code, the exe references no network library and contains no web address.
- **Keyboard.** The keyboard hook checks only each key's code to recognise the hotkey. Nothing is stored or logged.
- **Clipboard.** Read only at the moment of inserting, kept in memory until it is restored (at most 3 seconds), never written to disk.
- **Files.** Only `%LOCALAPPDATA%\HotPaste\settings.json` (your phrases) and `%LOCALAPPDATA%\HotPaste\HotPaste.log`. The log holds service events only: no keys, no phrases, no insert history.
- **Registry.** Only the autostart entry `HKCU\...\Run\HotPaste`, and only if you turn it on.
- **Privileges.** No administrator rights.

### Check it yourself

1. **This exe was built by GitHub Actions from the public source.** Verify the signed provenance:
   ```powershell
   gh attestation verify HotPaste.exe --repo nortiboy555/hotpaste
   ```
2. **The running app has no network connections.** Empty output means none:
   ```powershell
   Get-NetTCPConnection -OwningProcess (Get-Process HotPaste).Id -ErrorAction SilentlyContinue
   ```
3. **Forbid it any network at the OS level.** HotPaste keeps working. Run in PowerShell as administrator:
   ```powershell
   New-NetFirewallRule -DisplayName "HotPaste: no network" -Direction Outbound -Program "$env:LOCALAPPDATA\Programs\HotPaste\HotPaste.exe" -Action Block
   ```
4. **Reproducible build.** The same source built with the same .NET SDK version (stated in the release notes) gives a byte-identical exe:
   ```powershell
   dotnet build HotPaste.csproj -c Release
   Get-FileHash bin\Release\net48\HotPaste.exe -Algorithm SHA256
   ```

## Self-test

`HotPaste.exe --selftest` opens its own window for about 15 seconds. It checks:

- CapsLock + digit inserts the phrase, and CapsLock does not toggle;
- the clipboard is restored, including the password case;
- the Ctrl+Shift and Ctrl+Alt modes;
- settings autosave.

Do not type while it runs. Results are shown in a window and saved to `%TEMP%\HotPaste-selftest.txt`.

## License

MIT
