#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
mode=${1:-release}
case "$mode" in
    debug|release) ;;
    *) echo "Usage: $0 [debug|release]" >&2; exit 64 ;;
esac
version=${CORVUS_VERSION:-0.4.2}
revision=${CORVUS_BUILD_NUMBER:-42}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $revision =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]
args=(-c "$mode" --arch arm64)
if [[ -n ${SPARKLE_DIR:-} ]]; then
    : "${SPARKLE_PUBLIC_KEY:?Sparkle builds require SPARKLE_PUBLIC_KEY}"
    args+=(-Xswiftc -F -Xswiftc "$SPARKLE_DIR" -Xlinker -rpath -Xlinker '@executable_path/../Frameworks')
fi
swift build "${args[@]}"
bin=$(swift build "${args[@]}" --show-bin-path)
app="${CORVUS_APP_PATH:-$PWD/dist/Corvus Hub.app}"
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
bundle="$staging/Corvus Hub.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
/usr/bin/ditto "$bin/CorvusHub_CorvusHub.bundle" "$bundle/Contents/Resources/CorvusHub_CorvusHub.bundle"
install -m 755 "$bin/CorvusHub" "$bundle/Contents/MacOS/CorvusHub"
cat > "$bundle/Contents/Info.plist" <<'PLIST'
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
plist="$bundle/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$plist"
plutil -replace CFBundleVersion -string "$revision" "$plist"
identity=${APPLE_DEVELOPER_ID:--}
sign_args=(--force --sign "$identity")
if [[ "$identity" != "-" ]]; then
    sign_args+=(--options runtime --timestamp)
fi
if [[ -n ${SPARKLE_DIR:-} ]]; then
    mkdir -p "$bundle/Contents/Frameworks"
    framework="$bundle/Contents/Frameworks/Sparkle.framework"
    ditto "$SPARKLE_DIR/Sparkle.framework" "$framework"
    core="$framework/Versions/Current"
    plutil -insert SUFeedURL -string "${SPARKLE_FEED_URL:-https://gabe-maxxing.github.io/corvus-hub/appcast.xml}" "$plist"
    plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$plist"
    plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
    plutil -insert SUAutomaticallyUpdate -bool NO "$plist"
    plutil -insert SURequireSignedFeed -bool YES "$plist"
    for helper in "$core"/XPCServices/*.xpc "$core/Updater.app" "$core/Autoupdate" "$core"; do
        codesign "${sign_args[@]}" "$helper"
    done
fi
plutil -lint "$plist"
if [[ "$identity" == "-" ]]; then
    codesign "${sign_args[@]}" "$bundle"
else
    codesign "${sign_args[@]}" --entitlements scripts/release-entitlements.plist "$bundle"
fi
codesign --verify --deep --strict "$bundle"
mkdir -p "$(dirname "$app")"
rm -rf "$app"
mv "$bundle" "$app"
printf '%s\n' "$app"
