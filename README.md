<div align="center">
  <img src="Resources/AppIcon.png" width="88" height="88" alt="SnapClip" />
  <h1>SnapClip</h1>
  <p><strong>A lightweight clipboard manager and screenshot tool for macOS</strong></p>
  <p>
    <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
  </p>
  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B-222222?logo=apple" alt="macOS 14 or later" />
    <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&amp;logoColor=white" alt="Swift 6" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-2874CA" alt="MIT License" /></a>
  </p>
  <p>
    <a href="https://github.com/realcoderandom/SnapClip/releases/latest"><strong>Download SnapClip</strong></a> ·
    <a href="#install">Install</a> · <a href="#features">Features</a> · <a href="#shortcuts">Shortcuts</a> ·
    <a href="#build-from-source">Build from source</a>
  </p>
</div>

![Clipboard history, screenshot tools, and a pinned shortcut reference over a code editor](docs/assets/overview.en.webp)

## Install

SnapClip is a native menu bar app for **macOS 14 Sonoma or later**. Grab the latest DMG from [GitHub Releases](https://github.com/realcoderandom/SnapClip/releases/latest) — `arm64` for Apple Silicon, or `x86_64` for Intel.

Open the DMG, drag SnapClip into Applications, then double-click it there. Once it’s running, click the SnapClip icon in the menu bar to see your clipboard history.

### In-app updates

Choose **Check for Updates…** from the menu bar to review release notes and install an update. SnapClip checks daily by default and shows a dot on the menu bar icon when an update is available. Turn off **Automatically check for updates** in **Settings → General** to check manually. SnapClip asks before installing and restarting.

If you're running v0.4.1 or earlier, manually install a version with the updater once. Updates preserve local history and settings. Because SnapClip uses ad hoc signing, macOS may ask you to grant Screen Recording or Accessibility access again.

### If macOS blocks SnapClip on first launch

The app in the DMG uses an ad hoc signature and hasn’t been notarized by Apple. On first launch, macOS may say it can’t verify the developer or check the app for malicious software.

If you see either warning, proceed only if you’re sure the DMG came from this repository’s GitHub Releases and hasn’t been tampered with.

1. Dismiss the alert and go to **System Settings → Privacy & Security**.
2. Scroll down to **Security**, find the message about SnapClip, and click **Open Anyway**. On some versions of macOS, click **Open** first to reveal this option.
3. Follow the prompts to confirm that you want to open SnapClip and authenticate if asked.

If you don’t see SnapClip in settings, double-click it in Applications again and return to settings. **Open Anyway** is available for about an hour after you try to open the app. See [Apple’s guide](https://support.apple.com/guide/mac-help/mh40616/mac) for details.

## Features

- **Clipboard history** — Browse, search, and filter text, links, and images you’ve copied. Pin favorites to the top.
- **Screenshots** — Capture a window or region, add annotations, and blur sensitive details. OCR and QR code scanning run locally.
- **Floating pins** — Keep text or images above other windows.

![Capturing code, searching clipboard history for “make”, and pinning previously copied commands above the editor](docs/assets/workflow.en.gif)

### Clipboard history

![Searching for “Capture” finds both an image and a text entry](docs/assets/clipboard.en.webp)

### Screenshots

![Selecting code and pointing to a line with an arrow](docs/assets/capture.en.gif)

### Floating pins

![Moving a pin, zooming in, and lowering its opacity](docs/assets/pin.en.gif)

### Text recognition and QR scanning

Select a region and choose **Recognize Text** (`O`) to extract text or **Scan QR Codes** (`Q`) to read QR codes. Each command runs only the selected scan. Both commands are also available in clipboard history and when you right-click a pinned image.

With automatic recognition enabled, SnapClip indexes both text and QR code contents in new clipboard images for search.

## Shortcuts

Customize these global shortcuts in **Settings → Shortcuts**.

| Shortcut | Action |
| --- | --- |
| `⌃1` | Take a screenshot |
| `⌥⇧V` | Toggle clipboard history |
| `⌥⇧P` | Pin the top clipboard item to screen |

<details>
<summary>During capture</summary>

| Shortcut | Action |
| --- | --- |
| `Return` | Confirm highlighted area, or copy current selection |
| `1` / `2` / `3` / `4` | Rectangle, arrow, pen, or pixelate / blur |
| Hold `Option` | Target full window on hover, or pause snapping while dragging or resizing |
| `O` / `Q` | Recognize text / Scan QR codes |
| `S` / `P` | Save as PNG / Pin to screen |
| `⌘Z` | Undo an annotation, cancel a drag, or restore the previous selection before confirming a new one |
| `Esc` | Step back one level at a time (cancel the current action → leave the tool → reselect → exit capture) |

</details>

<details>
<summary>In clipboard history</summary>

| Shortcut | Action |
| --- | --- |
| `↑` / `↓` | Move selection (hold `⌘` to jump to top or bottom) |
| `Tab` / `⇧Tab` | Switch filters |
| `⌘F` | Focus search |
| `Return` / `⌘Return` | Paste or copy (swappable in Settings) |
| `⇧Return` | Paste or copy as plain text (uses OCR text for images) |
| `⌘1` – `⌘9` | Run default action on numbered item |
| `Space` / `⌘Y` | Quick Look preview (use `⌘Y` while typing a search) |
| `⌘P` | Pin or unpin item at top of list |
| `⌘E` | Pin item to screen |
| `⌘O` | Open link, email, or file path |
| `⌘⌫` / `⌘Z` | Delete item / Undo deletion |
| `⌘/` | Show keyboard shortcuts |
| `Esc` | Close preview, clear search, or dismiss panel |

</details>

## Privacy and permissions

SnapClip stores clipboard history and images locally in `~/Library/Application Support/SnapClip/`. From **Settings → General → History**, you can jump straight to that folder, change the history limit, or clear unpinned items. Update checks contact GitHub Releases without uploading clipboard contents, screenshots, or recognition results.

Content flagged by other apps as sensitive, temporary, or auto-generated (such as passwords from a password manager) is skipped by default. About to share your screen? Set **Recent items in menu bar** to **Off** so previews stay hidden.

| Permission | Why it’s needed |
| --- | --- |
| Screen Recording | Required to take screenshots. |
| Accessibility | Lets SnapClip paste the selected item into the active app. Without this permission, SnapClip only copies it to the clipboard. |

## Build from source

Requires **Xcode 16 or later**. Source builds follow your macOS language settings and ship with both English and Simplified Chinese interfaces.

```bash
git clone https://github.com/realcoderandom/SnapClip.git
cd SnapClip
make run
```

Run `make test` for the test suite, or `make xcode` to open the project in Xcode.

<details>
<summary>Build & packaging commands</summary>

| Command | Result |
| --- | --- |
| `make app` / `make release` | Build a debug or release `build/SnapClip.app` |
| `make dmg` / `make dmg-all` | Package a DMG for your Mac’s architecture, or build separate Apple Silicon and Intel DMGs |
| `make test-updates` | Build and verify both update packages and feeds with a temporary signing key |
| `make clean-cache` / `make clean` | Clear build caches, or also remove apps and DMGs under `build/` |

To sign a local build with a specific certificate, run `SIGN_IDENTITY="Certificate Name" make app`. See the [Makefile](Makefile) and [bundling script](scripts/bundle_app.sh) for details.

Release maintainers can follow the [update signing guide (Simplified Chinese)](docs/updates.md) for one-time setup.

</details>

Under the hood, SnapClip is written in Swift 6: [SnapClipApp](Sources/SnapClipApp) handles the UI with AppKit and SwiftUI, while [SnapClipCore](Sources/SnapClipCore) powers screenshots via ScreenCaptureKit, on-device OCR via Vision, and full-text clipboard search with SQLite FTS5.

Found a bug or have an idea? [Open an issue](https://github.com/realcoderandom/SnapClip/issues). Released under the [MIT License](LICENSE).
