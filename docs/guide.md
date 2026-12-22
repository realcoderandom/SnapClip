# SnapClip User Guide

**English** · [简体中文](guide.zh-CN.md) · [Back to README](../README.md)

This guide covers detailed workflows, demos, and tips for using SnapClip day to day.

## Clipboard history

You copied a company name, then an email address. To paste the name into Excel, select cell `A3` and press `⌥⇧V` to open clipboard history. Press `↓` to select the company name, then `⌘↵` to paste it.

![Excel has cell A3 selected. In SnapClip, Qingyu Creative Ltd. is selected just below the more recent email address.](assets/scenes/excel-history.en.webp)

### Copy, paste, and quick actions

- **Default actions**: By default, `Return` copies the item and closes the panel, while `⌘Return` pastes it directly into the previous app. Choose **… → Default Action** at the top right to swap them. Both shortcuts fall back to copy if Accessibility permission or a paste target is missing.
- **Numbered shortcuts & double-click**: Double-click an item, click its number, or press `⌘1`–`⌘9` to run the default action on the first nine results. Hold `⌘` to highlight numbers. You can turn off double-clicking in the **…** menu (**Double-click to perform Return action**).
- **Context menu & pinning**: Press `⌘P` to pin an item to the screen (the panel closes automatically). Right-click an item to **Copy and Keep Open**, **Pin to Top**, or delete it.
- **Clearing & undo**: Choose **… → Clear Unpinned Items…** at the top right to clear unpinned items across all categories (including items hidden by search). After deleting or clearing items, click **Undo** at the top within 8 seconds to restore them.
- **Shortcut cheatsheet**: Choose **… → Keyboard Shortcuts** or press `⌘/` inside the panel.

<details>
<summary>Demo · Reuse a pinned code review prompt in an AI coding assistant</summary>

Press `⌥⇧V` in the prompt box, select the pinned prompt, and press `Space` to preview it. Press `Return` to copy the full prompt, then `⌘V` to paste it. Add a question about the current change, such as “Could retrying this request create two orders?”

![Selecting a pinned prompt in SnapClip, pasting it into the assistant, and asking about duplicate orders](assets/workflow.en.gif)

</details>

### Searching, previewing, and partial copy

Start typing as soon as the panel opens. Press `Tab` to switch filters and `↑` / `↓` to select an item.

- Click an item or press `Space` to **expand it in place**. Press `Space` again to collapse it. Drag to select part of a short entry.
- Hover over the timestamp or expand an entry to see the **source app**. You can also search by app name.
- Images show an **uncropped thumbnail**. The **All** tab shows dimensions only for the selected image. The **Image** tab shows dimensions for every image. Click the thumbnail to expand the entry. Hover over the expanded image to see its format and file size, or click it to zoom in.
- **Full-text reader**: Long entries expand to a four-line summary in the list. Click **Preview Full Text** or press `⌘Y` to read in the same panel:
  - Click **AA** to adjust font size and line spacing.
  - Press `⌘F` to find text, and `⌘G` / `⇧⌘G` to jump between matches.
  - Press `⌘C` to copy the selection (or the entire entry if nothing is selected).
  - Press `Esc` to close Find first, then return to the list.

For example, when checking for duplicate orders, search history for `is_test`, open the old SQL query with `⌘Y`, and copy just the `WHERE` clause into a new query:

![A search for is_test in SnapClip history opens a SQL query with just the five lines of the WHERE clause selected](assets/scenes/02-sql-partial.en.webp)

<details>
<summary>Demo · Copy the filter conditions and find duplicate orders</summary>

![Selecting five lines of SQL in SnapClip and reusing them to find two orders with the same request ID](assets/clipboard.en.gif)

</details>

## Screenshots and GIF recording

Before sharing an error, press `⌃1` to select the API response, press `4` to redact the authorization token, press `8` and drag from a blank spot toward the error to draw a numbered arrow, and press `Return` to copy the annotated screenshot.

- **Capturing panels and menus**: Press the screenshot shortcut (default `⌃1`) while clipboard history, recognition results, or a menu is open. Hold `⌥` and click to select the whole panel or menu, or drag to include a menu and its submenu together.
- **Capturing behind the history panel**: Choose **More Options → Capture Selection** inside the history panel.
- **Recording a GIF**: Select an area and press `G` (or choose **More → Record GIF**) to record up to 30 seconds with the pointer, then preview, retake, or save.

<details>
<summary>Demo · Capture an API response table and pin it beside your code</summary>

![Selecting the order API response table, pressing P to pin it, and switching back to the editor to copy request_id](assets/capture.en.gif)

</details>

## Floating pins

In the API docs, press `⌃1`, drag around the response table, then press `P` to pin it. Switch back to your editor and hover over the pinned image until the pointer becomes a text cursor. Drag to select `idempotency_key` and press `⌘C` to copy just the field name.

![The idempotency_key field is selected in a screenshot of the orders API pinned beside createOrder.ts](assets/scenes/03-pin-select.en.webp)

- **Moving & copying**: With no text selected, `⌘C` copies the whole image. Drag a blank area or hold `Space` while dragging to move the pin.
- **Code indentation**: For monospaced code, SnapClip estimates indentation, spaces, and blank lines from the image. Select a whole line to include its indentation, or just a variable name to copy it without extra spaces. If line numbers or comments appear out of order, right-click and choose **Recognize Text** to review and edit the layout before copying.
- **Large images & settings**: For images over four megapixels, right-click and choose **Select Text in Image**. You can turn off **Live Text in pinned images** in **Settings → General** and still use **Recognize Text** and **Scan QR Codes**.

## Text recognition and QR scanning

- **On-demand scanning**: After selecting a capture region, choose **Recognize Text** (`O`) to extract text or **Scan QR Codes** (`Q`) to read QR codes. Each command runs only the selected scan. Both are also available in clipboard history and in a pinned image’s right-click menu.
- **In clipboard history**: Expand an image and click **Recognize Text** or **Scan QR Codes** below the thumbnail. Existing results open immediately; right-click the button to copy them directly. In the preview overlay, you can select or temporarily edit text, copy individual QR codes, or use **…** to rescan or clear results. Press `Esc` to return to the list (edits apply only to the open preview).
- **Automatic search indexing**: With automatic recognition enabled, SnapClip indexes both text and QR code contents in new clipboard images for search. Matching image rows show one line of context; click the corresponding scan button to jump to the match.

## History management, privacy, and updates

### Storage and excluded apps

- **History storage**: Open **Settings → General → History** to reveal `~/Library/Application Support/SnapClip/`, change the history limit, or clear unpinned items.
- **Screen sharing**: Set **Recent items in menu bar** to **Off** before sharing your screen so menu previews stay hidden.
- **Excluding apps**: Go to **Settings → General → History → Excluded apps → Manage…**, or right-click a history item and choose **Stop Recording Copies from “…”**. Existing items stay in history and copy/paste works normally; resuming recording only affects future copies. SnapClip infers the source primarily from the frontmost app, so rapid app switches or background copies may affect accuracy.

### In-app updates

Choose **Check for Updates…** from the menu bar to review release notes and install an update. SnapClip checks daily by default and shows a dot on the menu bar icon when an update is available. Turn off **Automatically check for updates** in **Settings → General** to check manually. SnapClip always asks before installing and restarting.

Updates preserve local history and settings. Because SnapClip uses ad hoc signing, macOS may ask you to grant Screen Recording or Accessibility access again after an update.
