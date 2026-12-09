# VibeShot

A small, free, native macOS screenshot, screen-recording and markup utility. Everything runs locally — no account, no server, no subscription, no third-party packages.

[![Latest release](https://img.shields.io/github/v/release/cjstremick/VibeShotMac?color=blue)](https://github.com/cjstremick/VibeShotMac/releases/latest)
[![Total downloads](https://img.shields.io/github/downloads/cjstremick/VibeShotMac/total)](https://github.com/cjstremick/VibeShotMac/releases)
[![Platform](https://img.shields.io/badge/macOS-15%2B-lightgrey)](https://github.com/cjstremick/VibeShotMac)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

## Install

```sh
brew tap cjstremick/tap
brew trust --cask cjstremick/tap/vibeshot
brew install --cask vibeshot
```

Or [download the latest release](https://github.com/cjstremick/VibeShotMac/releases/latest), unzip it and drag **VibeShot** to **Applications**.

Then find the target icon in the menu bar and grant Screen Recording when macOS asks.

> **First launch on current builds:** the downloadable app is ad-hoc signed, not yet notarized, so macOS may say it cannot check it for malicious software. Open it that once with **right-click → Open → Open**, or clear the flag with:
>
> ```sh
> xattr -dr com.apple.quarantine /Applications/VibeShot.app
> ```
>
> Building from source skips this entirely, and notarization is coming — after that the extra step disappears.

## What it does

**Capture.** Press **Control–Option–Shift–S** or click the menu-bar target icon.

**Annotate.** Arrows, plain lines, text, numbered steps, stickers, highlights and blur. Crop, undo, redo. Then copy the result, save a PNG, print it, or hand it to the system Share/AirDrop sheet.

**Record.** Press **Control–Option–Shift–R** or use **Record Region**. During the countdown and while recording, a red border and subtle dim mark the captured area; the **Stop** button appears just outside it once capture starts (the menu-bar icon also turns red and offers Stop Recording). Press Stop, then choose where to save the H.264 `.mp4`. The border and Stop control are excluded from the recording itself. Recording is video-only in this version; audio and animated GIF export are planned follow-ups.

**Settings (⌘,).** Choose what happens when a recording finishes — ask where to save, save to a chosen folder, or copy the video to the clipboard — add a 3/5/10-second countdown centered in the selected region, and optionally include the pointer with click ripples and scroll arrows in the recording.

**It stays out of the way.** The app lives in the menu bar while idle. An editor brings up the Dock icon and normal File/Edit/Tools menus. Multiple captures can remain open. The editor supports scrolling and trackpad pinch zoom; smaller windows use the toolbar's overflow menu.

## Requirements

macOS **15 (Sequoia) or later**. Universal build — Apple silicon and Intel.

## Shortcuts

| Action | Shortcut |
|---|---|
| Capture region (while idle) | ⌃⌥⇧S |
| Record region (while idle) | ⌃⌥⇧R |
| Copy screenshot (text selection while editing text) | ⌘C |
| Save PNG / Print / Close | ⌘S / ⌘P / ⌘W |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Selection / Arrow / Line / Rectangle | S / A / L / R |
| Highlighter | H |
| Sticker | E |
| Numbered step / Text / Blur / Crop | C / T / B / K |
| Finish text / Cancel text editing | ⌘Return / Escape |
| Delete selected annotation | Delete |

Text wraps at the screenshot edge and keeps the same layout after you accept it. Choose Highlighter (H) and drag over text or an area. It starts in translucent yellow; use the color picker for another color and Selection (S) to move or resize the highlight.

Choose Sticker (E) to open the emoji palette, pick a reaction or symbol, then click the screenshot to stamp it. Stamps are ordinary annotations, so Selection (S) can reposition, scale or delete them.

Tool letters apply while the canvas has focus, not while typing. Escape restores existing text or discards a new text annotation. Crop applies when you finish dragging.

## Build and run

Requires macOS **15 or later** and Apple's free Command Line Tools. Full Xcode and Apple Developer Program membership are optional.

```sh
# Once, if Apple's developer tools are not installed:
xcode-select --install

# From the repository root:
./scripts/test.sh
./scripts/run.sh
```

The app is built at `build/VibeShot.app` and ad-hoc signed for local use. `run.sh` asks you to quit another running VibeShot first so the two copies do not compete for the hotkey. Grant Screen Recording permission to VibeShot when macOS asks, then retry capture. Do not turn on Launch at Login for a temporary build path.

For prerequisites, stable installation, Xcode, permissions and troubleshooting, see [Build and run](docs/BUILD_AND_RUN.md). For verification details and remaining manual checks, see [Implementation status](docs/IMPLEMENTATION_STATUS.md). The original assessment is in [Project review](docs/PROJECT_REVIEW.md).

## Development and releases

Swift + AppKit, with a minimal SwiftUI app entry point. ScreenCaptureKit handles still capture and screen recording; AVFoundation writes H.264 `.mp4`; Core Graphics and Core Image handle pixel output and blur. No external packages.

- `VibeShot/VibeShot/`: app source and assets.
- `Tests/RegressionTests.swift`: local rendering and editor regression checks.
- `scripts/`: repeatable build, run and test commands.
- `VibeShot/VibeShot.xcodeproj`: optional Xcode project.
- `.github/workflows/`: CI and tagged-release packaging.

`./scripts/build.sh` builds for the current Mac architecture. A release workflow packages both Apple silicon and Intel slices. Homebrew packaging does not remove macOS security requirements.

`./scripts/release.sh 1.4.1` runs the checks, bumps the version, commits and tags locally; add `--push` to publish. See [Releasing](docs/RELEASING.md).

Built with AI assistance. Contributions and small, verifiable changes are welcome. See [Contributing](CONTRIBUTING.md), the [repository review](docs/REPOSITORY_REVIEW.md), and [LICENSE](LICENSE).
