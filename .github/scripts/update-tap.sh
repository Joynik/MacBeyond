#!/usr/bin/env bash
set -euo pipefail

: "${GH_TOKEN:?Set HOMEBREW_TAP_TOKEN}"
source_repo=Joynik/MacBeyond
tap_repo=Joynik/homebrew-tap
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Reconcile the newest published stable version, even when rerunning an older tag.
version=$(gh api --paginate "repos/$source_repo/releases" \
  --jq '.[] | select(.draft == false and .prerelease == false) | .tag_name' \
  | grep -E '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' | sort -V | tail -n 1)
archive="MacBeyond-$version-macos-arm64.zip"
gh release download "$version" --repo "$source_repo" --dir "$work_dir" \
  --pattern "$archive" --pattern SHA256SUMS
checksum=$(sha256sum "$work_dir/$archive" | cut -d ' ' -f 1)
grep -Fxq "$checksum  $archive" "$work_dir/SHA256SUMS"

git clone --depth 1 --branch main "https://github.com/$tap_repo.git" "$work_dir/tap"
cd "$work_dir/tap"
branch="bump-macbeyond-$version"
file=Casks/macbeyond.rb
cat > "$file" <<CASK
cask "macbeyond" do
  version "$version"
  sha256 "$checksum"

  url "https://github.com/$source_repo/releases/download/#{version}/MacBeyond-#{version}-macos-arm64.zip"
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
end
CASK
ruby -c "$file"
git add -- "$file"
git diff --cached --check
if git diff --cached --quiet; then
  echo "The Homebrew cask is already current."
  exit 0
fi

# Preserve an existing update PR on retries. The branch name is shared with the tap updater.
pr=$(gh pr list --repo "$tap_repo" --base main --head "$branch" --state open \
  --json number,headRefOid,isCrossRepository \
  --jq '.[] | select(.isCrossRepository == false) | [.number,.headRefOid] | @tsv')
if [[ -z "$pr" ]]; then
  if [[ -n "$(git ls-remote --heads origin "refs/heads/$branch")" ]]; then
    git fetch --depth 1 origin "refs/heads/$branch"
    git show "FETCH_HEAD:$file" | cmp - "$file"
  else
    git -c user.name='github-actions[bot]' \
      -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
      commit -m "macbeyond $version"
    git -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
      push origin "HEAD:refs/heads/$branch"
  fi
  pr_url=$(gh pr create --repo "$tap_repo" --base main --head "$branch" \
    --title "macbeyond $version" --body "Install MacBeyond $version using the verified release archive and SHA-256.")
  pr=$(gh pr view "$pr_url" --repo "$tap_repo" --json number,headRefOid --jq '[.number,.headRefOid] | @tsv')
fi

IFS=$'\t' read -r number head_sha <<< "$pr"
[[ -n "$number" && -n "$head_sha" ]]
if ! result=$(gh pr merge "$number" --repo "$tap_repo" --auto --squash --match-head-commit "$head_sha" 2>&1); then
  case "$result" in
    *"Branch does not have required protected branch rules"*|*"Pull request is in clean status"*)
      gh pr merge "$number" --repo "$tap_repo" --squash --match-head-commit "$head_sha"
      ;;
    *) printf '%s\n' "$result" >&2; exit 1 ;;
  esac
else
  printf '%s\n' "$result"
fi
