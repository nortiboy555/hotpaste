#!/bin/bash
# End-to-end tests. Needs the Accessibility permission for HotPaste.
# Opens its own test window for ~10 seconds and posts key presses ONLY while that window is key.
# Your clipboard and keyboard layout are restored afterwards. Do not type while it runs.
set -uo pipefail
cd "$(dirname "$0")"

APP="${APP:-$HOME/Applications/HotPaste.app}"
OUT="$(mktemp -d)"
fails=0

run() { # name open-flags hotpaste-args...
    local name=$1 flags=$2
    shift 2
    echo "== $name"
    # shellcheck disable=SC2086
    open -n -W $flags --stdout "$OUT/$name.out" --stderr "$OUT/$name.err" -a "$APP" --args "$@"
    sed 's/^/   /' "$OUT/$name.out"
    if ! grep -q "RESULT PASS" "$OUT/$name.out"; then
        fails=$((fails + 1))
        sed 's/^/   stderr: /' "$OUT/$name.err"
    fi
}

run settings "-g" --selftest-settings
run window "" --selftest

echo
if [[ $fails -eq 0 ]]; then echo "ALL SELFTESTS PASSED"; else echo "$fails SELFTEST GROUP(S) FAILED (logs in $OUT)"; fi
exit $((fails > 0))
