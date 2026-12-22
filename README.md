<div align="center">
  <img src="docs/icon.png" width="112" alt="Shot icon">
  <h1>Shot</h1>
  <p><b>Capture. Annotate. Paste.</b><br>A native macOS screenshot tool that opens instantly, copies automatically, and never clutters your Desktop.</p>
</div>

<p align="center"><img src="docs/hero.png" alt="Shot's annotation editor" width="760"></p>

## Why

macOS screenshots land on your Desktop as files you then have to find, mark up and delete. Snagit fixes that, but it's heavy and paid. Shot does the one thing most people actually want:

1. Press **⌘4**.
2. Drag a region, or just click a window.
3. The editor appears **instantly** and the image is **already on your clipboard**.
4. Mark it up. Every change re-copies automatically.
5. Paste it into Slack, a PR, a doc. Close the window. Nothing was saved.

It is about 1 MB, written in Swift with AppKit, ScreenCaptureKit and a little SwiftUI. No Electron, no network, no account, no analytics.

## The flow

| | |
|---|---|
| **⌘4** | Drag any region. Optionally snap to windows on hover, or show a pixel loupe (both off by default, in Preferences). |
| **⌘5** | Repeat the last region. Great for before/after shots. |
| **⌘6** | The whole screen under your cursor. |
| **⌘7** | Copy text from the screen. Drag over anything and the recognised text is on your clipboard (on-device OCR). |
| **Editor** | Opens in a blink with the capture already copied. |
| **Esc** | Deselect, then close. The clipboard keeps your last result. |
| **⌘S** | Only now does a file get written, if you want one. |

The screen is frozen the moment you press the shortcut, so what you crop is exactly what you saw, tooltips and hover states included. While dragging, hold **Space** to move the selection, **⇧** for a square and **⌥** to grow from the centre. Every shortcut can be changed in Preferences.

Also in the menu bar: capture after a 3, 5 or 10 second delay, and a **Recent Captures** list kept in memory only.

## Annotation tools

| Tool | Key | Notes |
|---|---|---|
| Select | `V` | Move, resize, restyle. Arrow keys nudge, ⇧ nudges ×10 |
| Arrow | `A` | Tapered, single or double-headed. Hold ⇧ to snap to 45° |
| Line | `L` | |
| Rectangle | `R` | Outline or filled. ⇧ for a square |
| Ellipse | `O` | ⇧ for a circle |
| Pen | `P` | Smoothed freehand |
| Highlight | `H` | |
| Spotlight | `S` | Dims everything outside the box |
| Text | `T` | Pill labels. ⇧↩ for a new line, double-click to edit |
| Step | `N` | Auto-numbered badges for tutorials |
| Blur | `B` | Real Gaussian blur of the pixels beneath |
| Pixelate | `X` | Mosaic redaction |
| Crop | `C` | Drag, then ↩ |

The options bar under the toolbar shows only what the current tool needs. **Beautify** wraps a capture in a gradient backdrop with padding, rounded corners and a shadow, and you can **drag the finished image** from the toolbar straight into Slack, Mail or Finder.

Redaction is done on the actual pixels before export, so blurred or pixelated content cannot be recovered from the copied image. Undo and redo are unlimited (⌘Z, ⇧⌘Z). Colours and stroke width restyle the selected shape live.

## Install

With Homebrew:

```bash
brew install --cask rishabhpandyacom/tap/shot
```

Or with one line:

```bash
curl -fsSL https://raw.githubusercontent.com/RishabhPandyacom/shot/main/scripts/install.sh | bash
```

Or by hand:

Download the latest `Shot-x.y.z.dmg` from the [Releases](../../releases) page, open it and drag **Shot** to **Applications**.

Shot isn't notarized, so macOS will ask you to confirm the first launch: right-click **Shot** and choose **Open**, then **Open** again. (Or, once: `xattr -dr com.apple.quarantine /Applications/Shot.app`.)

On first launch Shot asks for **Screen Recording** permission. That is how macOS lets any app take screenshots. After granting it, quit and reopen Shot.

Requires macOS 14 or later, Apple Silicon.

## Build from source

```bash
git clone https://github.com/RishabhPandyacom/shot.git
cd shot
./scripts/build.sh          # builds build/Shot.app
./scripts/build.sh --dmg    # also builds build/Shot-<version>.dmg
```

Only the Swift toolchain is needed (Xcode or Command Line Tools). There are no dependencies.

## How it is built

```
Sources/Shot
├── App/        menu-bar app, capture orchestration, recents
├── Capture/    ScreenCaptureKit grab, frozen-screen overlay with loupe, on-device OCR
├── Windows/    onboarding, preferences, shortcut recorder
├── Editor/     canvas, tool model with undo history, SwiftUI toolbar
├── Render/     annotation model, one renderer shared by screen and export
└── Support/    theme tokens, preferences, Carbon hotkeys, HUD, debug self-test
```

- **One renderer.** The live canvas and the exported bitmap run the same drawing code, so what you see is what you paste.
- **Capture first, crop second.** ScreenCaptureKit snapshots each display, a layer-backed overlay shows the frozen frame, and the crop is taken from those pixels.
- **Value-type history.** Each commit snapshots the annotation array, so undo, redo and crop are cheap and exact.
- **Fast by construction.** Display lists and Core Image are pre-warmed, displays are captured in parallel, the screenshot is a cached layer, and redaction layers are built off the main thread.
- **No permissions beyond Screen Recording.** Global shortcuts use Carbon hot keys, so no Accessibility access is needed.

### Self-test

A debug build runs unit checks and then drives the real canvas with synthetic mouse events, verifying drawing, redaction, spotlight, text, undo, crop, framing and export (37 checks, run in CI on every push):

```bash
swift build
.build/debug/Shot --selftest /tmp/shot-test
```

## Privacy

Shot has no network code, and text recognition runs on-device. Screenshots exist only in memory and on your clipboard until you choose to save one.

## License

[MIT](LICENSE) © 2026 Rishabh Pandya
