# Releasing

Releases are built and published by `.github/workflows/release.yml` when a `vMAJOR.MINOR.PATCH` tag is pushed. Nothing becomes public until the tag reaches `origin`.

## Quick path

```sh
./scripts/release.sh 1.4.1     # tests, bump, commit and tag locally
./scripts/release.sh --push    # push main and the tag; publishes
```

`./scripts/release.sh 1.4.1 --push` does both in one step. To go back to just the local tag, drop `--push`.

## What the script does

1. Refuses unless you are on `main` with no tracked changes, and the tag is new locally and on `origin`.
2. Runs `./scripts/test.sh` (skip with `--no-test`).
3. Sets the `VERSION` default in `scripts/build.sh` and both `MARKETING_VERSION` entries in `VibeShot/VibeShot.xcodeproj/project.pbxproj`.
4. Commits `Release X.Y.Z` and creates the annotated tag `vX.Y.Z`.
5. With `--push`, pushes `main` and the tag, which starts the release workflow.

## What the tag triggers

1. Regression checks and the Xcode project build.
2. A universal `arm64` + `x86_64` app packaged as `build/VibeShot.zip`, ad-hoc signed.
3. `build/vibeshot.rb`, a Homebrew cask generated from the zip's SHA-256.
4. A GitHub release for the tag with generated release notes and both assets.
5. An update to `cjstremick/homebrew-tap`, only when the `TAP_GITHUB_TOKEN` secret is configured. Otherwise the cask ships as a release asset only.

## Before tagging

- `main` is green in CI and the applicable [manual acceptance checks](IMPLEMENTATION_STATUS.md) are done.
- Commit messages on `main` read well: GitHub generates the release notes from them.
- No secrets, private screenshots or personal paths are in the tree.

## If a release is wrong

A published tag and release can be replaced, but the Homebrew tap commit must be reverted separately:

```sh
gh release delete v1.4.1 --yes
git push origin --delete v1.4.1
git tag -d v1.4.1
```

Fix the problem, then run the release again. Do not reuse a tag for different content.

## Signing and notarization

The workflow builds an ad-hoc-signed app; it does not perform Developer ID signing or notarization. Do not describe these downloads as notarized. No certificate or tap token is needed for ordinary contributions.
