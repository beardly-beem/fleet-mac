#!/bin/zsh
# The approval key survives a rebuild: build the app, print its public key, build it again
# (a new build number and a new ad hoc signature), and print the key again. Both must match.
# Creates the key on first run without any prompt. Touch ID is never asked for.
set -euo pipefail
cd "${0:A:h}/.."
dest=.build/check-app
key() {
  scripts/bundle.sh --dest "$dest" | grep -E "error:|warning:" || true
  "$dest/Chloe.app/Contents/MacOS/Chloe" --approval-key
}
first=$(key)
build1=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$dest/Chloe.app/Contents/Info.plist")
sleep 1
second=$(key)
build2=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$dest/Chloe.app/Contents/Info.plist")
if [[ "$first" == "$second" && "$build1" != "$build2" ]]; then
  echo "PASS  key survives a rebuild: build $build1 and build $build2 export the same key"
else
  echo "FAIL  key survives a rebuild: build $build1 printed $first, build $build2 printed $second"
  exit 1
fi
