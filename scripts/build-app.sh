#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
mode=${1:-release}
case "$mode" in
    debug|release) ;;
    *) echo "Usage: $0 [debug|release]" >&2; exit 64 ;;
esac
swift build -c "$mode" --arch arm64
bin=$(swift build -c "$mode" --arch arm64 --show-bin-path)
app="$PWD/dist/Corvus Hub.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
/usr/bin/ditto "$bin/CorvusHub_CorvusHub.bundle" "$app/Contents/Resources/CorvusHub_CorvusHub.bundle"
install -m 755 "$bin/CorvusHub" "$app/Contents/MacOS/CorvusHub"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>Corvus Hub</string>
  <key>CFBundleExecutable</key><string>CorvusHub</string>
  <key>CFBundleIdentifier</key><string>gent.corvus.hub</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Corvus Hub</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.4.2</string>
  <key>CFBundleVersion</key><string>42</string>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>gent.corvus.hub</string>
    <key>CFBundleURLSchemes</key><array><string>corvus-hub</string></array>
  </dict></array>
  <key>NSRemindersFullAccessUsageDescription</key><string>Corvus Hub reads and edits the iCloud Reminders lists you select.</string>
  <key>NSAppleEventsUsageDescription</key><string>Corvus Hub reads and edits notes in the iCloud Notes folders you select.</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
