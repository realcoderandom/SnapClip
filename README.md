<div align="center">
  <img src="Resources/AppIcon.png" width="96" height="96" alt="SnapClip App Icon" />
  <h1>SnapClip</h1>
  <p>
    A fast, minimalist native macOS productivity tool combining <strong>Clipboard History</strong>,
    <strong>Smart Screenshots &amp; Annotations</strong>, <strong>Floating Screen Pins</strong>,
    and <strong>On-Device OCR / QR Recognition</strong> in one seamless workflow.
  </p>
  <p>
    <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
  </p>
  <p>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple" alt="macOS 14.0+" />
    <img src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" alt="Swift 6.0" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
  </p>
</div>

---

## Core Workflow

1. **Clipboard History (`⌥⇧V`)**
   - The menu bar shows the five most recent copies by default, regardless of pin status. Hover or pause on a row with the arrow keys to preview its contents, source, and copy time. Link previews omit credentials, queries, and fragments. Click or press Return to copy the full text, link, or image without pasting.
   - Choose 3, 5, or 8 under **Preferences → General → History**. Select **Off** to hide menu summaries and previews when sharing your screen.
   - Low-overhead `NSPasteboard` monitoring that automatically ignores concealed/transient entries from password managers (such as 1Password).
   - Persistent SQLite storage with **FTS5 trigram full-text search**, content-hash deduplication, pinning/favorites, category filtering, direct paste or copy, and undoable deletion (`⌘Z`).
   - **Smart semantic recognition** for copied text: HEX/RGB color swatches, email addresses, phone numbers, local file paths (reveal in Finder), and code snippets.
   - Choose whether Return, double-click, and `⌘1–⌘9` copy or paste a record. The resizable panel also includes Quick Look (`Space` / `⌘Y`) and a shortcuts guide (`⌘/`).
   - **On-device OCR & QR indexing** for clipboard images (on-demand by default for low power usage, or optional low-priority background indexing), allowing you to search past screenshots by their text content.

2. **Smart Screenshot & Annotation (`⌥⇧A`)**
   - Powered by `ScreenCaptureKit` (`SCScreenshotManager`) to freeze the active display cleanly.
   - **Hover to select a window, pane, card, or image.** SnapClip checks visible edges in the frozen screenshot and falls back to the enclosing region or window when boundaries are unclear. Click or press Return to lock the highlighted area. Drag to draw your own selection.
   - See the app name and pixel dimensions, then move the selection or resize it with eight handles.
   - Dragging a new selection or resizing it snaps the moving edges to nearby image boundaries and shows dashed guides. Moving the selection and drawing annotations stay free.
   - **Built-in vector annotations & privacy redaction**:
     - Rectangle (`1`), Arrow (`2`), Freehand pen (`3`), Mosaic pixelate & Gaussian blur brush (`4`), Undo (`⌘Z`).
     - 5 high-contrast colors (Red, Yellow, Blue, Green, White) and 3 stroke/brush sizes.
   - Floating action bar right beside the selection: **Copy** (`↵`, saved to clipboard history), **Pin to Screen** (`P`, floats in place), **OCR / QR Recognition** (`O`), and **Save PNG** (`S`).

3. **Floating Screen Pins (`⌥⇧P` or one-click from Capture / Clipboard)**
   - Frameless, always-on-top floating panels (`NSPanel`) for both images and selectable text cards.
   - Drag to move, scroll wheel to smoothly zoom, hover toolbar & right-click menu for opacity presets (`100%` / `85%` / `65%` / `45%`), reset zoom, copy, run on-device OCR/QR on pinned images, or press `Esc` to close.

4. **On-Device AI Recognition (Apple Vision)**
   - Deeply integrated across screenshot capture, clipboard history, and pinned images.
   - Runs 100% locally via Apple's `Vision` framework (multi-language OCR for Chinese / English / Japanese + QR & barcode decoding) — zero network latency, your data never leaves your Mac.
   - One-click to open detected QR links, copy extracted text, or pin recognized text directly to the desktop.

> **Note:** The application UI is currently localized in Simplified Chinese (`zh-Hans`). Contributions for English and other localizations are welcome!

## Keyboard Shortcuts

### Global Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌥⇧V` | Toggle Clipboard History |
| `⌥⇧A` | Start Smart Screenshot (Window / Region / Annotate / OCR) |
| `⌥⇧P` | Pin the first clipboard history item to the screen |

### Screenshot Overlay

Open **Preferences → Shortcuts** for the capture controls. Once per capture, hovering over a detected region briefly shows an Option-key hint beside its dimensions. When reselecting, press `⌘Z` to restore the previous selection and annotations before confirming a new selection.

| Shortcut | Action |
| --- | --- |
| `1` / `2` / `3` / `4` | Toggle Rectangle / Arrow / Freehand / Mosaic & Blur tool |
| Hold `⌥` | Hover to select the entire window, or temporarily disable edge snapping while dragging or resizing |
| `⌘Z` | Cancel the current drag, restore the previous selection before reselecting, or undo the last stroke |
| `↵` | Lock the highlighted region or window, or copy an existing selection |
| `P` | Pin selection to screen |
| `O` | Run on-device OCR / QR recognition |
| `S` | Save selection as PNG |
| `Esc` | Cancel a drag, leave the current tool, return to selection, or exit capture |

Moving or resizing the crop keeps annotations anchored to the captured image. Switching between mosaic and Gaussian blur affects new strokes only. Cancelling a save or encountering a write error preserves the selection and annotations.

### Clipboard History Panel

| Shortcut | Action |
| --- | --- |
| `↑` / `↓` (`⌘↑` / `⌘↓`) | Focus and navigate the list (jump to top / bottom) |
| `Tab` / `⇧Tab` | Switch category. In the list, `⌘←` / `⌘→` work too |
| `⌘F` | Focus the search field and select the query |
| `↵` / `⌘↵` | Default action (Paste or Copy) / Alternate action. Both copy when paste is unavailable |
| `⇧↵` | Use the default action with plain text. Images require recognized text |
| `⌘1` – `⌘9` | Perform the default action on the numbered item |
| `Space` / `⌘Y` | Quick Look preview. Use `⌘Y` while editing a query |
| `⌘P` / `⌘E` / `⌘O` | Pin item / Pin to screen / Open link, email, or file path |
| `⌘⌫` / `⌘Z` | In the list, delete the selection / undo consecutive deletions together within 8 seconds of the last deletion |
| `⌘/` | Toggle shortcuts cheatsheet |
| `Esc` | Dismiss preview or shortcuts / Clear search / Close panel |

## Project Structure

```text
SnapClip/
├── Package.swift                      # SwiftPM manifest (Swift 6 / macOS 14+)
├── SnapClip.xcodeproj/                # Native Xcode project (Cmd+R ready)
├── Makefile                           # Common build, test, and bundle commands
├── Resources/
│   ├── Info.plist                     # LSUIElement menu bar app config & usage descriptions
│   ├── SnapClip.entitlements          # App entitlements
│   └── AppIcon.{icns,png,svg}         # App icon assets
├── Sources/
│   ├── SnapClipCore/                  # Platform core engine (independently unit-testable)
│   │   ├── Models/                    # ClipboardItem, PinItem, VisionResult, AppSettings
│   │   ├── Clipboard/                 # ClipboardStore, SQLite FTS5 DB, Monitor, TextInspector
│   │   ├── Capture/                   # ScreenCaptureService, Geometry, Annotations & Renderer
│   │   ├── Vision/                    # VisionRecognitionService, ClipboardVisionIndexer
│   │   └── System/                    # HotKeyManager (Carbon), PermissionsManager
│   └── SnapClipApp/                   # AppKit + SwiftUI UI layer
│       ├── App/                       # SnapClipApp, AppDelegate, AppCoordinator
│       ├── Shared/                    # FloatingPanel, PasteService, StatusHUD
│       └── Features/                  # MenuBar, Clipboard, Capture, Pin, Vision, Settings
├── Tests/
│   └── SnapClipCoreTests/             # Unit tests for storage, text inspection, capture & Vision
└── scripts/
    ├── bundle_app.sh                  # Builds via SwiftPM and packages a signed .app bundle
    ├── package_dmg.sh                 # Creates a DMG in a temporary directory
    └── generate_app_icon.swift        # Generates AppIcon assets
```

## Getting Started

### Requirements

- **macOS 14.0+** (Sonoma or later)
- **Xcode 16+** or **Swift 6.0+**

### Build & Run from CLI

```bash
git clone https://github.com/realcoderandom/SnapClip.git
cd SnapClip

# Run unit tests (storage deduplication/persistence, annotations, and on-device OCR/QR)
make test

# Build and package build/SnapClip.app (debug)
make app

# Build release .app bundle
make release

# Package DMG for current architecture, or both arm64 & x86_64
make dmg
make dmg-all

# Build and launch SnapClip.app
make run
```

### Local files and cleanup

- Use `make run` for development and `make test` for tests. `make app`, `make release`, and `make run` share `build/SnapClip.app`. Running with ⌘R in Xcode creates a separate copy in DerivedData.
- `make dmg` and `make dmg-all` write `build/SnapClip-<version>-<arch>.dmg`. The script removes the temporary app when it exits.
- `make clean-cache` removes the project's `.build/` directory and keeps the app and DMGs in `build/`. `make clean` removes both directories. Both commands leave Xcode caches outside the project untouched.
- Clipboard history and images live in `~/Library/Application Support/SnapClip/`. Open it with the folder button in Settings → General → History. Both cleanup commands preserve this data.

### Prebuilt DMG Releases

Prebuilt `arm64` (Apple Silicon) and `x86_64` (Intel) `.dmg` packages are built automatically via GitHub Actions on tagged releases (`v*`). Because releases currently use free ad-hoc signing without Apple notarization, if macOS Gatekeeper blocks the first launch after dragging `SnapClip.app` into `/Applications`, run:

```bash
xattr -cr /Applications/SnapClip.app
```

### Open in Xcode

```bash
make xcode
# or: open SnapClip.xcodeproj
```

## Permissions & Code Signing

- **Screen Recording** allows SnapClip to capture a window or selected area. macOS handles the initial permission prompt. If access is still unavailable, open Screen Recording settings from the SnapClip menu or go to **Preferences → Permissions**. After enabling SnapClip, follow any system instructions and trigger capture again.
- **Accessibility** (optional, for direct paste):
  Go to **System Settings → Privacy & Security → Accessibility** and allow `SnapClip`. Without it, SnapClip gracefully falls back to copying to the clipboard.
- **Code Signing Tip**:
  By default, `scripts/bundle_app.sh` and `SnapClip.xcodeproj` use ad-hoc signing (`-`), or automatically pick a local `"SnapClip Dev"` certificate if present in your keychain. Because macOS resets Screen Recording / Accessibility permissions whenever an ad-hoc-signed binary is rebuilt, you can optionally create a self-signed code-signing certificate named `SnapClip Dev` in Keychain Access (or pass `SIGN_IDENTITY="Your Certificate" make app`) to keep permissions across rebuilds.

## License

SnapClip is released under the [MIT License](LICENSE).
