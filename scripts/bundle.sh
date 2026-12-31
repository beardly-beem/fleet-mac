#!/bin/zsh
# Build the release binary, assemble Fleet.app, sign it ad hoc and install it.
#
#   scripts/bundle.sh                 install to ~/Applications/Fleet.app
#   scripts/bundle.sh --dest <dir>   a check copy somewhere else
#
# Only the install in ~/Applications is the real Fleet. A copy anywhere else is a check copy
# with its own identity, so checks never share the user's settings, state, notifications, crash
# dialogs, links or login item: the bundle id com.example.chloe.check.<checkout folder>,
# the name "Fleet Check <checkout folder>", and no chloe:// scheme. The app refuses to run a
# check copy as the full app (AppDelegate).
#
# Every build gets a new CFBundleVersion (a timestamp), so each one is a different signed
# app to macOS. That is what a real rebuild looks like to notifications and Touch ID.
set -euo pipefail
cd "${0:A:h}/.."

install="$HOME/Applications"
dest="$install"
if [[ "${1:-}" == "--dest" ]]; then dest="$2"; fi

name="Fleet"
bundle_id="com.example.chloe"
display_name="$name"
check_copy=0
if [[ "${dest:A}" != "${install:A}" ]]; then
  check_copy=1
  # The checkout folder (fleet-mac, or a worker's worktree), with what a bundle id can't hold made "-".
  checkout="${${PWD:t}//[^A-Za-z0-9-]/-}"
  bundle_id="$bundle_id.check.$checkout"
  display_name="Fleet Check $checkout"
fi
short_version="0.1.0"
build_number="$(date -u +%Y%m%d%H%M%S)"

swift build -c release --product FleetApp -Xswiftc -warnings-as-errors
bin="$(swift build -c release --show-bin-path)/FleetApp"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
app="$stage/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/$name"
cp Resources/chloe-512.png "$app/Contents/Resources/"
# The notification chimes (scripts/make-chimes.py). The app copies them to ~/Library/Sounds, where notifications find them.
cp Resources/Sounds/*.caf "$app/Contents/Resources/"

# App icon: the agent's picture filling the macOS icon shape (scripts/make-icon.py makes the
# 1024 pixel master). Every size, up to 512@2x, is scaled down from it, never up.
iconset="$stage/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon-1024.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  if (( size == 512 )); then cp Resources/AppIcon-1024.png "$iconset/icon_512x512@2x.png"
  else sips -z $((size * 2)) $((size * 2)) Resources/AppIcon-1024.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null; fi
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"

plutil -create xml1 "$app/Contents/Info.plist"
plist() { plutil -insert "$1" "-$2" ${3+"$3"} "$app/Contents/Info.plist"; }
plist CFBundleName string "$display_name"
plist CFBundleDisplayName string "$display_name"
plist CFBundleExecutable string "$name"
plist CFBundleIdentifier string "$bundle_id"
plist CFBundlePackageType string APPL
plist CFBundleShortVersionString string "$short_version"
plist CFBundleVersion string "$build_number"
# The commit the app was built from, for hang reports. "+changes" when the tree had edits.
commit="$(git rev-parse --short HEAD)"
git diff --quiet HEAD -- Sources Package.swift || commit="$commit+changes"
plist ChloeCommit string "$commit"
plist CFBundleIconFile string AppIcon
plist LSMinimumSystemVersion string 26.0
plist NSPrincipalClass string NSApplication
plist NSHighResolutionCapable bool true
if (( check_copy )); then
  plist ChloeCheckCopy bool true
else
  # chloe://card/<id>, chloe://chat and chloe://board open the native board (AppLink).
  plist CFBundleURLTypes array
  plist CFBundleURLTypes.0 dictionary
  plist CFBundleURLTypes.0.CFBundleURLName string "$bundle_id.link"
  plist CFBundleURLTypes.0.CFBundleURLSchemes array
  plist CFBundleURLTypes.0.CFBundleURLSchemes.0 string chloe
fi
plist NSAppTransportSecurity dictionary
plist NSAppTransportSecurity.NSAllowsLocalNetworking bool true
plutil -lint "$app/Contents/Info.plist" >/dev/null

codesign --force --sign - --identifier "$bundle_id" "$app"
codesign --verify --deep --strict "$app"

mkdir -p "$dest"
# rsync writes new files and renames them into place, so a running copy is never patched in place.
rsync -a --delete "$app/" "$dest/$name.app/"
codesign --verify --deep --strict "$dest/$name.app"
echo "Installed $dest/$name.app ($short_version, build $build_number)"
