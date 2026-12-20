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
    <a href="#install">Install</a> · <a href="#features">Features</a> · <a href="#shortcuts">Shortcuts</a> ·
    <a href="#build-from-source">Build from source</a>
  </p>
</div>

![SnapClip pixelates the authorization token in an order API screenshot and marks the 504 Gateway Timeout error with a numbered red arrow](docs/assets/scenes/01-annotate.en.webp)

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

- **Clipboard history** — Search and filter copied text, links, and images. Right-click a command or AI prompt and choose **Pin to Top** to keep it handy.
- **Screenshots** — Capture a window or region, add annotations, and blur sensitive details. OCR and QR code scanning run locally.
- **Floating pins** — Keep text or images above other windows.

<details>
<summary>Demo · Reuse a pinned code review prompt in an AI coding assistant</summary>

Press `⌥⇧V` in the prompt box, select the pinned prompt, and press Space to preview it. Press Return to copy the full prompt, then `⌘V` to paste it. Add a question about the current change, such as “Could retrying this request create two orders?”

![Selecting a pinned prompt in SnapClip, pasting it into the assistant, and asking about duplicate orders](docs/assets/workflow.en.gif)

</details>

### Clipboard history

You copied a company name, then an email address. To paste the name into Excel, select cell `A3` and press `⌥⇧V` to open clipboard history. Press `↓` to select the company name, then `⌘↵` to paste it.

![Excel has cell A3 selected. In SnapClip, Qingyu Creative Ltd. is selected just below the more recent email address.](docs/assets/scenes/excel-history.en.webp)

By default, Return copies the item and closes the panel. `⌘Return` pastes it into the previous app. Choose **… → Default Action** at the top right to swap these actions. Both shortcuts copy if Accessibility permission or a paste target is missing.

Start typing as soon as the panel opens. Press `Tab` to switch filters and `↑` or `↓` to select an item. Click an item or press Space to expand it in place. Press Space again to collapse it. Drag to select part of a short entry. Image dimensions appear beside the title. Hover over the thumbnail to see its format and file size, or click it for a larger view.

Long entries expand to a four-line summary. Select or hover over the row and click **Preview Full Text**, or press `⌘Y` to read in the same panel. Use **AA** to adjust type size and spacing. Press `⌘F` to find text and `⌘G` or `⇧⌘G` to move between matches. Press `⌘C` to copy the selection or the entire entry if nothing is selected. Esc closes Find first, then returns to the list.

To check for duplicate orders, search history for `is_test`, open the old SQL query with `⌘Y`, and copy just the `WHERE` clause into the new query.

![A search for is_test in SnapClip history opens a SQL query with just the five lines of the WHERE clause selected](docs/assets/scenes/02-sql-partial.en.webp)

<details>
<summary>Demo · Copy the filter conditions and find duplicate orders</summary>

![Selecting five lines of SQL in SnapClip and reusing them to find two orders with the same request ID](docs/assets/clipboard.en.gif)

</details>

Double-click an item, click its number, or press `⌘1` through `⌘9` to run the default action. The first nine results show their numbers. Hold `⌘` to highlight them. Double-clicking is enabled by default. To turn it off, uncheck **Double-click to perform Return action** in the **…** menu.

Press `⌘P` to pin the item to the screen. The panel closes once the pin appears. Right-click an item to choose **Copy and Keep Open**, pin it to the top of the list, or delete it.

Choose **… → Clear Unpinned Items…** at the top right and confirm to clear unpinned items across all categories, including items hidden by search. After deleting or clearing items, click **Undo** at the top within 8 seconds to restore them.

Choose **… → Keyboard Shortcuts** at the top right or press `⌘/` to see common shortcuts.

### Screenshots

Before sharing an error, press `⌃1` to select the API response and `4` to redact the authorization token. Press `8` and drag from a blank spot toward the error to draw a numbered arrow. Press Return to copy the annotated screenshot.

Press the screenshot shortcut (default `⌃1`) while clipboard history, recognition results, or a menu is open. Hold `⌥` and click to select the whole panel or menu. Drag to include a menu and its submenu together. To capture what's behind the history panel, choose **More Options → Capture Selection** in the panel.

<details>
<summary>Demo · Capture an API response table and pin it beside your code</summary>

![Selecting the order API response table, pressing P to pin it, and switching back to the editor to copy request_id](docs/assets/capture.en.gif)

</details>

**Record a GIF** — Select an area and press `G` (or choose **More → Record GIF**) to record up to 30 seconds with the pointer, then preview, retake, or save.

### Floating pins

In the API docs, press `⌃1`, drag around the response table, then press `P` to pin it. Switch back to your editor and hover over the pinned image until the pointer becomes a text cursor. Drag to select `idempotency_key` and press `⌘C` to copy just the field name.

![The idempotency_key field is selected in a screenshot of the orders API pinned beside createOrder.ts](docs/assets/scenes/03-pin-select.en.webp)

With no selection, `⌘C` copies the whole image. Drag a blank area or hold Space while dragging to move the pin.

For monospaced code, SnapClip estimates indentation, spaces and blank lines from the image. Select a whole line to include its indentation, or just a variable name to copy it without extra spaces. If line numbers or comments appear out of order, right-click and choose **Recognize Text** to review and edit the layout before copying.

For images over four megapixels, right-click and choose **Select Text in Image**. You can turn off **Live Text in pinned images** in **Settings → General** and still use **Recognize Text** and **Scan QR Codes**.

### Text recognition and QR scanning

Select a region and choose **Recognize Text** (`O`) to extract text or **Scan QR Codes** (`Q`) to read QR codes. Each command runs only the selected scan. Both commands are also available in clipboard history and when you right-click a pinned image.

In clipboard history, expand an image and click **Recognize Text** or **Scan QR Codes** below the thumbnail. If results are available, the button opens them immediately. Right-click it to copy the results. In the preview, you can select or edit text, copy individual QR codes, or use **…** to rescan or clear results. Press `Esc` to return to the list. Edits apply only to the open preview.

With automatic recognition enabled, SnapClip indexes both text and QR code contents in new clipboard images for search. The image row shows one line of matching context. Click the corresponding scan button to jump to the match.

## Shortcuts

Customize these global shortcuts in **Settings → Shortcuts**.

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
| `T` / `⌘Return` | Add text / finish editing. Press Return for a new line |
| `V` | Select marks. Shift-click to select multiple marks or double-click text and numbers to edit |
| `⌘A` / `⌘D` / `Delete` | Select all marks, duplicate, delete |
| Arrow keys | Move by 1 pixel, or 10 pixels with Shift |
| Hold `Shift` while drawing | Draw squares and circles or snap directions to 45° increments |
| `Tab` | Hide or show the toolbar. Drag the left grip to move it |
| Hold `Option` | Target full window on hover, or pause snapping while dragging or resizing |
| `O` / `Q` | Recognize text / Scan QR codes |
| `S` / `P` | Save as PNG / Pin to screen |
| `G` | Record the selected area as a GIF |
| `⌘Z` | Undo an annotation, cancel a drag, or restore the previous selection before confirming a new one |
| `⇧⌘Z` | Redo |
| `Esc` | Cancel the current action or step back |

</details>

<details>
<summary>In clipboard history</summary>

| Shortcut | Action |
| --- | --- |
| `↑` / `↓` | Move selection (hold `⌘` to jump to top or bottom) |
| `Tab` / `⇧Tab` | Switch filters |
| `⌘F` | Focus search |
| `Return` / `⌘Return` | Copy / paste (swappable in Settings) |
| `⇧Return` | Paste or copy as plain text (uses OCR text for images) |
| `⌘1` – `⌘9` | Run default action on numbered item |
| `Space` / `⇧Space` | Toggle inline details / Insert a space in search |
| `⌘Y` | Toggle Quick Look or the full-text reader for long entries |
| `⌘P` | Pin the selected item to the screen |
| `⌘A` / `⌘C` | Select all or copy within a short entry. Copy uses the full entry when no text is selected. |
| `⌘⌫` / `⌘Z` | Delete item / Undo deletion. While editing a search, these keys act on the text first. |
| `⌘/` | Show or hide common shortcuts |
| `Esc` | Deselect text, close preview, clear search, or dismiss panel |

</details>

## Privacy and permissions

SnapClip stores clipboard history and images locally in `~/Library/Application Support/SnapClip/`. From **Settings → General → History**, you can jump straight to that folder, change the history limit, or clear unpinned items. Update checks contact GitHub Releases without uploading clipboard contents, screenshots, or recognition results.

Content flagged by other apps as sensitive, temporary, or auto-generated (such as passwords from a password manager) is skipped by default. About to share your screen? Set **Recent items in menu bar** to **Off** so previews stay hidden.

To skip new copies from specific apps, go to **Settings → General → History → Excluded apps → Manage…**, or right-click a history item and choose **Stop Recording Copies from “…”**. Existing items stay in history, and you can still copy and paste normally. Resuming recording only affects future copies. SnapClip infers the source primarily from the frontmost app, so fast app switches and background copies can affect accuracy.

| Permission | Why it’s needed |
| --- | --- |
| Screen Recording | Required for screenshots and GIF recording. |
| Accessibility | Lets SnapClip paste the selected item into the active app. Without this permission, SnapClip only copies it to the clipboard. |

## Build from source

Requires **Xcode 16 or later**. Source builds follow your macOS language settings and ship with both English and Simplified Chinese interfaces.

```bash
git clone https://github.com/realcoderandom/SnapClip.git
cd SnapClip
make run
```

Run `make test` for the test suite, or `make xcode` to open the project in Xcode.

**For daily debugging**, open `SnapClip.xcodeproj`, select SnapClip and press ⌘R. Xcode and `make run` share `build/Debug/SnapClip.app`. Only one main instance runs per user. Quit SnapClip from the menu bar before switching builds.

If macOS keeps asking for permission after code changes, run `security find-identity -v -p codesigning` to list available certificates. Put `CODE_SIGN_IDENTITY = SnapClip Dev` in `Resources/Debug.local.xcconfig`, replacing the example name with your certificate name. This file applies only to local Debug builds. You may need to grant access again and restart the app once after switching identities. Without a local override, [ad hoc signing](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements) can trigger new prompts after a rebuild.

<details>
<summary>Build & packaging commands</summary>

| Command | Result |
| --- | --- |
| `make app` | Build `build/Debug/SnapClip.app` with Xcode |
| `make release` | Package `build/SnapClip.app` with SwiftPM |
| `make dmg` / `make dmg-all` | Package a DMG for your Mac’s architecture, or build separate Apple Silicon and Intel DMGs |
| `make test-updates` | Build and verify both update packages and feeds with a temporary signing key |
| `make clean-cache` / `make clean` | Clear build caches, or also remove apps and DMGs under `build/` |

To sign a local build with a specific certificate, run `SIGN_IDENTITY="Certificate Name" make app`. See the [Makefile](Makefile) and [bundling script](scripts/bundle_app.sh) for details.

Release maintainers can follow the [update signing guide (Simplified Chinese)](docs/updates.md) for one-time setup.

</details>

Under the hood, SnapClip is written in Swift 6: [SnapClipApp](Sources/SnapClipApp) handles the UI with AppKit and SwiftUI, while [SnapClipCore](Sources/SnapClipCore) powers screenshots via ScreenCaptureKit, on-device OCR via Vision, and full-text clipboard search with SQLite FTS5.

See the [architecture guide (Simplified Chinese)](docs/architecture/README.md) for module boundaries, data flows, and testing guidance.

Found a bug or have an idea? [Open an issue](https://github.com/realcoderandom/SnapClip/issues). Released under the [MIT License](LICENSE).
