#!/bin/bash
# Cut a VibeShot release: bump versions, run checks, commit, tag, push.
# The pushed tag triggers .github/workflows/release.yml, which builds the
# universal app, publishes the GitHub release and updates the Homebrew tap.
#
# Usage: ./scripts/release.sh 1.4.2 [--skip-tests]
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
SKIP_TESTS=0
[[ "${2:-}" == "--skip-tests" ]] && SKIP_TESTS=1

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Usage: ./scripts/release.sh MAJOR.MINOR.PATCH [--skip-tests]" >&2
  exit 1
fi

CURRENT=$(sed -n 's/^VERSION="${VERSION:-\(.*\)}"$/\1/p' scripts/build.sh)
if [[ -z "$CURRENT" ]]; then
  echo "Could not read VERSION from scripts/build.sh" >&2
  exit 1
fi
if [[ "$VERSION" == "$CURRENT" ]]; then
  echo "scripts/build.sh already says $VERSION; nothing to bump." >&2
  exit 1
fi

if [[ -n "$(git status --porcelain)" ]]; then
  echo "Working tree is not clean; commit or stash first." >&2
  exit 1
fi
BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [[ "$BRANCH" != "main" ]]; then
  echo "Releases are cut from main (currently on '$BRANCH')." >&2
  exit 1
fi
git fetch -q origin
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
  echo "Tag v$VERSION already exists." >&2
  exit 1
fi

# The release workflow builds from the tag, so pick up anything merged while
# we were working before tagging the bump commit.
git pull -q --rebase origin main

echo "Bumping $CURRENT -> $VERSION"
sed -i '' "s|^VERSION=\"\${VERSION:-$CURRENT}\"$|VERSION=\"\${VERSION:-$VERSION}\"|" scripts/build.sh
sed -i '' "s|MARKETING_VERSION = $CURRENT;|MARKETING_VERSION = $VERSION;|g" \
  VibeShot/VibeShot.xcodeproj/project.pbxproj
grep -c "MARKETING_VERSION = $VERSION;" VibeShot/VibeShot.xcodeproj/project.pbxproj | grep -qx 2 || {
  echo "Expected two MARKETING_VERSION settings in the Xcode project." >&2
  exit 1
}

if [[ "$SKIP_TESTS" -eq 0 ]]; then
  echo "Running regression suite..."
  ./scripts/test.sh
fi

git add scripts/build.sh VibeShot/VibeShot.xcodeproj/project.pbxproj
git commit -q -m "Bump version to $VERSION"
git push -q origin main
git tag -a "v$VERSION" -m "VibeShot $VERSION"
git push -q origin "v$VERSION"

echo "Pushed v$VERSION."
echo "Release run: https://github.com/cjstremick/VibeShotMac/actions/workflows/release.yml"
echo "Watch it with: gh run watch \$(gh run list --limit 1 --json databaseId --jq '.[0].databaseId') --exit-status"
