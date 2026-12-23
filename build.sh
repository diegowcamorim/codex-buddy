#!/bin/sh
# Builds Codex Buddy and copies it to /Applications (or ~/Applications).
set -e
cd "$(dirname "$0")"
NAME="Codex Buddy"; EXE=CodexBuddy; ID=io.github.diegowcamorim.codexbuddy
APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -o "$APP/Contents/MacOS/$EXE" Sources/*.swift -framework Cocoa
# The icon is the logo, drawn by the app itself.
T=$(mktemp -d); mkdir "$T/AppIcon.iconset"
"$APP/Contents/MacOS/$EXE" --icon "$T/icon.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$T/icon.png" --out "$T/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$T/icon.png" --out "$T/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$T/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$T"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleExecutable</key><string>$EXE</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>BuddySource</key><string>$(pwd | sed "s/&/\&amp;/g; s/</\&lt;/g")</string>
  <key>BuddyCommit</key><string>$(git rev-parse --short HEAD 2>/dev/null)</string>
  <key>LSMinimumSystemVersion</key><string>10.15</string>
</dict></plist>
PLIST
# Sign with a real identity when there is one (CODEX_BUDDY_SIGN_ID, else the first "Apple Development"
# certificate), so macOS keeps the Accessibility permission (used to type slash commands) across
# rebuilds. Ad-hoc signing changes identity every build, and the permission would need granting again.
SIGN_ID="${CODEX_BUDDY_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)}"
# No Apple certificate: use the local self-signed "Codex Buddy Local" one if it exists
# (./make-signing-cert.sh creates it). Its signature stays the same across rebuilds too.
if [ -z "$SIGN_ID" ] && security find-identity -p codesigning 2>/dev/null | grep -q '"Codex Buddy Local"'; then
  SIGN_ID="Codex Buddy Local"
fi
if [ -n "$SIGN_ID" ] && codesign --force --sign "$SIGN_ID" "$APP" >/dev/null 2>&1; then
  echo "Signed with $SIGN_ID"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1 || true
fi
echo "Built $APP"
# Copy it to /Applications (or ~/Applications) so it shows up in Launchpad, Spotlight and the
# Accessibility list, and can be reopened after quitting. CODEX_BUDDY_INSTALL_DIR picks another folder.
DIR="${CODEX_BUDDY_INSTALL_DIR:-/Applications}"
[ -w "$DIR" ] || { DIR="$HOME/Applications"; mkdir -p "$DIR"; }
DEST="$DIR/$NAME.app"
rm -rf "$DEST" && ditto "$APP" "$DEST" && echo "Installed $DEST"
printf '%s\n' "$DEST" > build/installed-path
