#!/usr/bin/env bash
set -euo pipefail

xcodebuild -quiet -project MacBeyond.xcodeproj -scheme MacBeyond -configuration Release \
  -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO \
  MARKETING_VERSION="$VERSION" build

app=Build/Release/MacBeyond.app
extension="$app/Contents/PlugIns/MacBeyondFinder.appex"
for bundle in "$app" "$extension"; do
  [[ "$(lipo -archs "$bundle/Contents/MacOS/$(basename "${bundle%.*}")")" == arm64 ]]
  [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$bundle/Contents/Info.plist")" == "$VERSION" ]]
done

codesign --force --sign - --entitlements Config/Finder.entitlements "$extension"
codesign --force --sign - --entitlements Config/App.entitlements "$app"
codesign --verify --deep --strict "$app"

archive="MacBeyond-$VERSION-macos-arm64.zip"
mkdir -p dist
ditto -c -k --keepParent "$app" "dist/$archive"
(cd dist && shasum -a 256 "$archive" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
