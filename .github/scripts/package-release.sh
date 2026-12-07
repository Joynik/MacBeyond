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

image="MacBeyond-$VERSION-macos-arm64.dmg"
staging_dir=$(mktemp -d)
trap 'rm -rf "$staging_dir"' EXIT
ditto "$app" "$staging_dir/MacBeyond.app"
ln -s /Applications "$staging_dir/Applications"
mkdir -p dist
hdiutil create -ov -volname MacBeyond -srcfolder "$staging_dir" -format UDZO "dist/$image"
