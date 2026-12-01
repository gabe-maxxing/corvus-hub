#!/bin/bash
set -euo pipefail
app="${1:?usage: package-release.sh app tag output}"
tag="${2:?missing tag}"
output="${3:?missing output directory}"
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
[[ "$tag" == "v$version" ]]
lipo "$app/Contents/MacOS/CorvusHub" -verify_arch arm64
codesign --verify --deep --strict "$app"
mkdir -p "$output"
output=$(cd "$output" && pwd)
name="Corvus-Hub-$tag-arm64"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

notarize() {
    xcrun notarytool submit "$1" --apple-id "${APPLE_ID:?}" --team-id "${APPLE_TEAM_ID:?}" \
        --password "${APPLE_APP_PASSWORD:?}" --wait --output-format json > "$stage/notary.json"
    [[ "$(plutil -extract status raw "$stage/notary.json")" == Accepted ]] || {
        cat "$stage/notary.json" >&2
        return 1
    }
}
if [[ -n ${APPLE_DEVELOPER_ID:-} ]]; then
    ditto -c -k --keepParent "$app" "$stage/notarize.zip"
    notarize "$stage/notarize.zip"
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
fi
ditto -c -k --sequesterRsrc --keepParent "$app" "$output/$name.zip"
mkdir "$stage/image"
ditto "$app" "$stage/image/Corvus Hub.app"
ln -s /Applications "$stage/image/Applications"
hdiutil create -ov -volname 'Corvus Hub' -srcfolder "$stage/image" -format UDZO "$output/$name.dmg"
if [[ -n ${APPLE_DEVELOPER_ID:-} ]]; then
    codesign --force --timestamp --sign "$APPLE_DEVELOPER_ID" "$output/$name.dmg"
    notarize "$output/$name.dmg"
    xcrun stapler staple "$output/$name.dmg"
    xcrun stapler validate "$output/$name.dmg"
fi
(cd "$output" && shasum -a 256 "$name.dmg" "$name.zip" > SHA256SUMS)
