#!/usr/bin/env bash
set -euo pipefail

: "${GH_REPO:?Set GH_REPO to the source repository}"
: "${RELEASE_TAG:?Set RELEASE_TAG to the published tag}"
source_repo=$GH_REPO
version=$RELEASE_TAG
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]

release=$(gh api "repos/$source_repo/releases/latest")
if [[ "$(jq -er '.tag_name' <<< "$release")" != "$version" ]]; then
  echo "Skipping $version because it is no longer the latest release."
  exit 0
fi

image="MacBeyond-$version-macos-arm64.dmg"
if ! checksum=$(jq -er --arg image "$image" '
  .assets[]
  | select(.name == $image and .state == "uploaded")
  | .digest
  | strings
  | capture("^sha256:(?<checksum>[0-9a-f]{64})$").checksum
' <<< "$release"); then
  printf 'Missing SHA-256 digest for %s\n' "$image" >&2
  exit 1
fi

file=Casks/macbeyond.rb
cat > "$file" <<CASK
cask "macbeyond" do
  version "$version"
  sha256 "$checksum"

  url "https://github.com/$source_repo/releases/download/#{version}/MacBeyond-#{version}-macos-arm64.dmg"
  name "MacBeyond"
  desc "Finder actions and macOS menu bar utilities"
  homepage "https://github.com/$source_repo"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :golden_gate

  app "MacBeyond.app"

  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/MacBeyond.app"]
  end

  uninstall quit: "local.macbeyond.app"
end
CASK
ruby -c "$file"
git add -- "$file"
git diff --cached --check
if git diff --cached --quiet; then
  echo "The Homebrew cask is already current."
  exit 0
fi

git -c user.name='github-actions[bot]' \
  -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit -m "chore(macbeyond): update to $version"
git pull --rebase origin main
git push origin HEAD:main
