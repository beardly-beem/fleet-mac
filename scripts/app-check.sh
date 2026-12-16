#!/bin/zsh
# Run one of the app's headless checks against its own sandbox copy of the board server.
#
#   scripts/app-check.sh native-parity
#
# Builds the app bundle into .build/check-app (the installed app is left alone) and runs
# `Chloe --check <name>`. Everything happens off screen. No permission is asked for.
set -euo pipefail
cd "${0:A:h}/.."
dest=.build/check-app
scripts/bundle.sh --dest "$dest" | grep -E "error|warning|Installed"
# The check copy must never be the real Chloe: its own bundle id and no chloe:// scheme.
info="$dest/Chloe.app/Contents/Info.plist"
id="$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$info")"
if [[ "$id" != com.kadebeem.chloe.check.* ]] \
   || /usr/libexec/PlistBuddy -c "Print CFBundleURLTypes" "$info" >/dev/null 2>&1; then
  echo "FAIL  the check copy has the real app's identity (bundle id $id, or a chloe:// scheme)" >&2
  exit 1
fi
# The web board for the parity checks runs in fleet-bench's page driver, so the app has no web view.
swift build -c release --product fleet-bench -Xswiftc -warnings-as-errors 2>&1 | grep -E "error|warning" || true
export CHLOE_PAGE_DRIVER="$(swift build -c release --show-bin-path)/fleet-bench"
# The check copy always quits when this script ends, however it ends.
# A check that crashed must not leave state that makes the next launch ask, in a real alert,
# whether to reopen its windows. So the check copy never saves or restores window state.
# The help check launches with two menu shortcuts remapped, as System Settings > Keyboard >
# App Shortcuts stores them, in the launch arguments so the app's real settings stay untouched.
extra=()
[[ "$1" == help ]] && extra=(-NSUserKeyEquivalents '{ "Done" = "^@j"; "Search\U2026" = "^@l"; }')
# The list clipping check asks for scroll bars always shown, as a Mac with a mouse plugged in
# does. The app must still use overlay bars.
[[ "$1" == list-clipping ]] && extra=(-AppleShowScrollBars Always)
"$dest/Chloe.app/Contents/MacOS/Chloe" --check "$1" -ApplePersistenceIgnoreState YES -NSQuitAlwaysKeepsWindows NO "${extra[@]}" &
app=$!
trap 'kill $app 2>/dev/null || true' EXIT INT TERM HUP
wait $app
