#!/bin/bash
# Privacy audit of HotPaste. Checks the BUILT programs, not only the sources: what they link,
# which system functions they import, which strings they contain, and whether the running app
# has any network connection. Read-only: it never runs the code it inspects.
# Usage: audit/audit.sh   (after ./build.sh and, for the Windows part, a windows/ build)
set -uo pipefail
cd "$(dirname "$0")/.."

MAC_BIN="build/HotPaste.app/Contents/MacOS/HotPaste"
WIN_EXE="windows/bin/Release/net48/HotPaste.exe"
fail=0

section() { printf '\n== %s\n' "$1"; }
sha256() { if command -v shasum >/dev/null; then shasum -a 256 "$1"; else sha256sum "$1"; fi; }
ok() { echo "OK    $1"; }
bad() { echo "FAIL  $1"; fail=1; }

# Anything that could send data out, start other programs, load code at run time or read other apps' windows.
SOURCE_PATTERNS='URLSession|NSURLConnection|NSURLRequest|CFNetwork|CFSocket|CFStream|CFHTTP|import Network|getaddrinfo|socket\(|NSTask|posix_spawn|NSAppleScript|NSXPC|DistributedNotification|dlopen|AXUIElementCopyAttributeValue|System\.Net|HttpClient|WebClient|WebRequest|TcpClient|UdpClient|Sockets|Process\.Start|Assembly\.Load|Reflection\.Emit|wininet|winhttp|ws2_32|urlmon|ShellExecute|https?://'
MAC_SYMBOLS='^_(socket|connect|getaddrinfo|gethostbyname|posix_spawn|posix_spawnp|execv|execve|execvp|popen|system|dlopen)$|URLSession|NSURLConnection|NSURLRequest|NSTask|CFSocket|CFStream|CFHTTP|_nw_|NSAppleScript|NSXPCConnection|NSDistributedNotificationCenter|AXUIElementCopyAttributeValue|AXUIElementCreateApplication'
MAC_FRAMEWORKS='Network\.framework|CFNetwork|WebKit|Security\.framework|SystemConfiguration'

section "1. Source code (macOS + Windows): network, process launch, dynamic code, reading other apps"
hits=$(grep -nE "$SOURCE_PATTERNS" Sources/*.swift windows/src/*.cs 2>/dev/null)
if [[ -z "$hits" ]]; then ok "no such API in $(cat Sources/*.swift windows/src/*.cs | wc -l | tr -d ' ') lines of code"; else bad "found:"; echo "$hits"; fi

section "2. macOS binary ($MAC_BIN)"
if [[ -f "$MAC_BIN" ]]; then
    frameworks=$(otool -L "$MAC_BIN" | grep -v ':$' | awk '{print $1}' | sort -u)
    if echo "$frameworks" | grep -qE "$MAC_FRAMEWORKS"; then bad "networking framework linked"; else ok "no networking framework linked"; fi
    echo "      frameworks: $(echo "$frameworks" | grep Frameworks | sed 's#.*/\([A-Za-z]*\)\.framework.*#\1#' | tr '\n' ' ')"
    symbols=$(nm -u "$MAC_BIN" 2>/dev/null | sort -u)
    found=$(echo "$symbols" | grep -E "$MAC_SYMBOLS")
    if [[ -z "$found" ]]; then ok "no network/process/UI-reading functions imported ($(echo "$symbols" | wc -l | tr -d ' ') imports checked)"; else bad "imports:"; echo "$found"; fi
    echo "      Objective-C classes: $(echo "$symbols" | grep '_OBJC_CLASS_\$_' | sed 's/.*_OBJC_CLASS_\$_//' | grep -v '^_Tt' | tr '\n' ' ')"
    urls=$(strings -a "$MAC_BIN" | grep -E '://|www\.' | sort -u)
    if [[ -z "$urls" ]]; then ok "no web addresses inside"; else bad "addresses:"; echo "$urls"; fi
    installed="$HOME/Applications/HotPaste.app/Contents/MacOS/HotPaste"
    if [[ -f "$installed" ]]; then
        if cmp -s "$installed" "$MAC_BIN"; then ok "the installed app (~/Applications) is byte-identical to this audited build"; else bad "the installed app differs from this build (run ./build.sh install)"; fi
    fi
    codesign --verify --strict "$(dirname "$(dirname "$(dirname "$MAC_BIN")")")" 2>/dev/null && ok "code signature intact (the binary was not modified after signing)" || bad "code signature broken"
else
    echo "SKIP  not built (run ./build.sh)"
fi

section "3. Windows exe ($WIN_EXE)"
if [[ -f "$WIN_EXE" ]]; then
    report="$(mktemp)"
    if dotnet run --project audit/ExeInspect -c Release -- "$WIN_EXE" > "$report" 2>&1; then
        ok "no forbidden types, no network DLLs, no web addresses (details below)"
    else
        bad "inspection found problems (details below)"
    fi
    sed 's/^/      /' "$report"
    rm -f "$report"
else
    echo "SKIP  not built (cd windows && dotnet build HotPaste.csproj -c Release)"
fi

section "4. Running HotPaste on this Mac: network connections"
pid=$(command -v pgrep >/dev/null && pgrep -x HotPaste | head -1)
if [[ -n "$pid" ]]; then
    conns=$(lsof -nP -a -p "$pid" -i 2>/dev/null)
    if [[ -z "$conns" ]]; then ok "process $pid has no network connections or listening ports"; else bad "connections:"; echo "$conns"; fi
else
    echo "SKIP  HotPaste is not running"
fi

section "5. What the apps store on disk"
echo "      macOS:   ~/Library/Application Support/HotPaste/snippets.json (your phrases)"
echo "               ~/Library/Logs/HotPaste.log (service events only; no keys, phrases, clipboard or insert history)"
echo "      Windows: %LOCALAPPDATA%\\HotPaste\\settings.json, %LOCALAPPDATA%\\HotPaste\\HotPaste.log (same rules)"
if [[ -f "$HOME/Library/Logs/HotPaste.log" ]]; then
    if grep -qvE '^[0-9TZ:+-]+ (started|loaded|issue:|accessibility|config error|secure input|cannot create|another instance)' "$HOME/Library/Logs/HotPaste.log"; then
        bad "unexpected log lines:"; grep -vE '^[0-9TZ:+-]+ (started|loaded|issue:|accessibility|config error|secure input|cannot create|another instance)' "$HOME/Library/Logs/HotPaste.log" | head
    else
        ok "macOS log contains only event lines ($(wc -l < "$HOME/Library/Logs/HotPaste.log" | tr -d ' ') lines checked)"
    fi
fi

section "6. Fingerprints (compare with a build you make yourself)"
[[ -f "$MAC_BIN" ]] && sha256 "$MAC_BIN" | sed 's/^/      /'
[[ -f "$WIN_EXE" ]] && sha256 "$WIN_EXE" | sed 's/^/      /'

echo
if [[ $fail -eq 0 ]]; then echo "AUDIT PASSED"; else echo "AUDIT FOUND PROBLEMS"; fi
exit $fail
