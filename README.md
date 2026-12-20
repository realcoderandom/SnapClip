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
    <a href="https://realcoderandom.github.io/SnapClip/?lang=en"><strong>Website</strong></a> ·
    <a href="https://github.com/realcoderandom/SnapClip/releases/latest"><strong>Download SnapClip</strong></a> ·
    <a href="#features">Features</a> · <a href="#install">Install</a> · <a href="#shortcuts">Shortcuts</a> ·
    <a href="#build-from-source">Build from source</a>
  </p>
</div>

![SnapClip pixelates the authorization token in an order API screenshot and marks the 504 Gateway Timeout error with a numbered red arrow](docs/assets/scenes/01-annotate.en.webp)

## Features

- **Clipboard history** — Instant full-text search across text, links, and images. Pin frequent commands or prompts to the top, preview long entries (`⌘Y`), and copy just the lines you need.
- **Screenshots & GIF recording** — Capture a region, window, or open menu (`⌃1`), annotate with arrows, step numbers, and redaction (pixelate, blur, or solid), or record a GIF up to 30 seconds (`G`).
- **Floating pins with Live Text** — Pin screenshots or text above other windows (`P` / `⌘P`). Select and copy field names or indented code straight from a pinned image without switching apps.
- **On-device OCR & QR scanning** — Extract text (`O`) or scan QR codes (`Q`) locally with Apple Vision, with optional automatic indexing so text inside clipboard images is searchable.

![A search for is_test in SnapClip history opens a SQL query with just the five lines of the WHERE clause selected](docs/assets/scenes/02-sql-partial.en.webp)

![The idempotency_key field is selected in a screenshot of the orders API pinned beside createOrder.ts](docs/assets/scenes/03-pin-select.en.webp)

> See the [User Guide](docs/guide.md) for GIF demos, detailed workflows, and tips.

## Install

Requires **macOS 14 Sonoma or later**.

1. Download the latest DMG from [GitHub Releases](https://github.com/realcoderandom/SnapClip/releases/latest) (`arm64` for Apple Silicon, `x86_64` for Intel).
2. Drag **SnapClip** into **Applications** and open it.
3. Click the SnapClip icon in the menu bar — use **Check for Updates…** anytime to stay up to date.

<details>
<summary>If macOS blocks SnapClip on first launch</summary>

SnapClip uses an ad hoc signature and isn’t notarized by Apple yet. If macOS warns that it can’t verify the developer (after confirming the DMG came from this repository’s GitHub Releases):

1. Dismiss the alert and open **System Settings → Privacy & Security**.
2. Scroll to **Security** and click **Open Anyway** next to SnapClip (on some macOS versions, click **Open** first).
3. Confirm and authenticate if prompted. See [Apple’s guide](https://support.apple.com/guide/mac-help/mh40616/mac) for details.

</details>

## Shortcuts

Customize global shortcuts in **Settings → Shortcuts**, or press `⌘/` inside clipboard history to view shortcuts anytime.

| Shortcut | Action |
| --- | --- |
| `⌃1` | Take a screenshot |
| `⌥⇧V` | Toggle clipboard history |

<details>
<summary>During capture</summary>

| Shortcut | Action |
| --- | --- |
| `Return` | Confirm highlighted area, or copy current selection |
| `1` / `2` / `3` / `4` | Rectangle, arrow, pen, redact (pixelate, blur or solid cover) |
| `5` / `6` / `7` / `8` / `9` | Ellipse, line, text, step number, highlighter |
| `T` / `⌘Return` | Add text / finish editing (`Return` inserts a new line) |
| `V` | Select marks (`Shift`-click for multiple, double-click text/numbers to edit) |
| `⌘A` / `⌘D` / `Delete` | Select all marks, duplicate, delete |
| Arrow keys | Move by 1 px (`Shift` for 10 px) |
| Hold `Shift` while drawing | Squares, circles, or 45° snapping |
| `Tab` | Toggle toolbar (drag left grip to move) |
| Hold `Option` | Target full window on hover, or pause snapping while resizing |
| `O` / `Q` | Recognize text / Scan QR codes |
| `S` / `P` / `G` | Save as PNG / Pin to screen / Record GIF |
| `⌘Z` / `⇧⌘Z` | Undo / Redo |
| `Esc` | Cancel current action or step back |

</details>

<details>
<summary>In clipboard history</summary>

| Shortcut | Action |
| --- | --- |
| `↑` / `↓` | Move selection (hold `⌘` to jump to top or bottom) |
| `Tab` / `⇧Tab` | Switch filters |
| `⌘F` | Focus search |
| `Return` / `⌘Return` | Copy / paste into previous app (swappable in Settings) |
| `⇧Return` | Paste or copy as plain text (uses OCR text for images) |
| `⌘1` – `⌘9` | Run default action on numbered item |
| `Space` / `⇧Space` | Toggle inline preview / Insert a space in search |
| `⌘Y` | Toggle Quick Look or full-text reader for long entries |
| `⌘P` | Pin the selected item to the screen |
| `⌘A` / `⌘C` | Select all or copy selection (copies full entry when nothing is selected) |
| `⌘⌫` / `⌘Z` | Delete item / Undo deletion |
| `⌘/` | Show or hide shortcuts |
| `Esc` | Deselect text, close preview, clear search, or dismiss panel |

</details>

## Privacy and permissions

- **Local-only data**: Clipboard history and images stay on your Mac (`~/Library/Application Support/SnapClip/`). Update checks only contact GitHub Releases and never upload your clipboard, screenshots, or OCR results.
- **Sensitive content protection**: Automatically skips concealed or temporary items (such as password managers), lets you exclude specific apps, and can hide menu bar previews while screen sharing.

| Permission | Why it’s needed |
| --- | --- |
| Screen Recording | Required for screenshots and GIF recording. |
| Accessibility | Lets SnapClip paste directly into the active app (without it, SnapClip copies only). |

## Build from source

Requires **Xcode 16 or later**. Ships with English and Simplified Chinese interfaces.

```bash
git clone https://github.com/realcoderandom/SnapClip.git
cd SnapClip
make run
```

Run `make test` for the test suite, or `make xcode` to open the project in Xcode.

Built with Swift 6: [SnapClipApp](Sources/SnapClipApp) (AppKit + SwiftUI) and [SnapClipCore](Sources/SnapClipCore) (ScreenCaptureKit, Apple Vision, SQLite FTS5).

<details>
<summary>Build, signing &amp; packaging commands</summary>

| Command | Result |
| --- | --- |
| `make app` | Build `build/Debug/SnapClip.app` with Xcode (shared with ⌘R) |
| `make release` | Package `build/SnapClip.app` with SwiftPM |
| `make dmg` / `make dmg-all` | Package DMG for current Mac, or both Apple Silicon & Intel |
| `make test-updates` | Build and verify update packages and feeds with a temporary key |
| `make clean-cache` / `make clean` | Clear build caches, or also remove artifacts under `build/` |

To avoid repeated macOS permission prompts during local debugging, set `CODE_SIGN_IDENTITY = <Certificate Name>` in `Resources/Debug.local.xcconfig` (find certificates via `security find-identity -v -p codesigning`).

See the [build & verification guide (zh-CN)](docs/architecture/build.md) and [update signing guide (zh-CN)](docs/updates.md) for details.

</details>

- Architecture & internals: [docs/architecture/README.md](docs/architecture/README.md) (zh-CN)
- Found a bug or have an idea? [Open an issue](https://github.com/realcoderandom/SnapClip/issues)
- License: [MIT](LICENSE)
