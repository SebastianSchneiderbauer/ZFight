<div align="center">

<img src="docs/images/icon.png" width="128" alt="ZFight icon">

# ZFight

**Cutouts and depth maps, on your Mac.**

Drop in an image to remove its background or generate a depth map.<br>
Everything runs locally on Apple Silicon. Your images never leave the machine.

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-111?style=flat-square&logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-only-111?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20Core%20ML-F05138?style=flat-square&logo=swift&logoColor=white)

</div>

<br>

<p align="center">
  <img src="docs/images/cutout.png" width="49%" alt="Background removal">
  <img src="docs/images/depth.png" width="49%" alt="Depth map with the Turbo colour map">
</p>

## What it does

| | |
| --- | --- |
| **Background removal** | Transparent cutout plus a clean matte. Soft or hard edges, feather, grow/shrink, threshold. |
| **Depth maps** | 16-bit depth with range, curve, smoothing, invert and subject-only masking. Greyscale, Turbo or Viridis preview. |
| **Compare** | Split view with a draggable divider, side by side, or hold <kbd>Space</kbd> to peek at the original. |
| **Parallax** | Tilt the image with the pointer to check how the depth map feels in 3D. |
| **Export** | PNG or 16-bit TIFF, one result or all at once. Never overwrites a file. Or copy straight to the clipboard. |
| **Local and private** | No network except model downloads you approve. Models unload themselves when idle. |

## Models

The built-in engine (Apple Vision) needs no download. Higher quality levels download a model the first
time you use them. ZFight asks first and shows the size, licence and source. Downloads resume after an
interruption and are checked against their checksums.

| Quality | Background removal | Depth map |
| --- | --- | --- |
| Built-in | Apple Vision · no download | — |
| Fast | BiRefNet Lite · 95 MB · MIT | Depth Anything V2 Small · 50 MB · Apache 2.0 |
| Balanced | BiRefNet · 496 MB · MIT | Depth Anything 3 Base · 234 MB · Apache 2.0 |
| Best | RMBG 2.0 · 245 MB · CC BY-NC 4.0 ⚠︎ | Depth Pro · 1.3 GB · Apple Sample Code Licence |

⚠︎ RMBG 2.0 is for non-commercial use only. Manage, delete or pin models in **Settings › Models**.

## Build and run

You need macOS 15 or later on Apple Silicon, with Xcode or just the Command Line Tools.

```bash
scripts/build_app.sh && open dist/ZFight.app
```

To package a `.dmg`:

```bash
scripts/make_dmg.sh
```

The build is ad-hoc signed, so macOS may ask you to allow it once in
**System Settings › Privacy & Security**. To sign with a Developer ID, set `SIGN_IDENTITY`; to also
notarise, set `NOTARY_PROFILE`.

Run the tests with:

```bash
swift test
```

## Keyboard

| Action | Keys | | Action | Keys |
| --- | --- | --- | --- | --- |
| Open image | <kbd>⌘</kbd> <kbd>O</kbd> | | Original / Cutout / Matte / Depth | <kbd>1</kbd> – <kbd>4</kbd> |
| Remove background | <kbd>B</kbd> | | Split compare | <kbd>\\</kbd> |
| Generate depth map | <kbd>D</kbd> | | Side by side | <kbd>⇧</kbd> <kbd>\\</kbd> |
| Export current | <kbd>⌘</kbd> <kbd>S</kbd> | | Parallax | <kbd>P</kbd> |
| Export all | <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>S</kbd> | | Peek at original | hold <kbd>Space</kbd> |
| Copy result | <kbd>⌘</kbd> <kbd>C</kbd> | | Fit / actual size | <kbd>⌘</kbd> <kbd>0</kbd> / <kbd>⌘</kbd> <kbd>1</kbd> |
| Cancel | <kbd>⌘</kbd> <kbd>.</kbd> | | Options panel | <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>I</kbd> |
| Unload all models | <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>U</kbd> | | | |

## Make it yours

Every colour, font, spacing and motion value comes from one file,
[`Sources/ZFight/Resources/theme.json`](Sources/ZFight/Resources/theme.json). To restyle the app
without rebuilding, copy it to `~/Library/Application Support/ZFight/theme.json`, edit it, and relaunch.

## Project layout

```
Sources/ZFight/
├── App/        app model, window, menus and shortcuts
├── Canvas/     Metal canvas: zoom, pan, compare, parallax
├── Core/       image loading, processing, export, settings
├── ML/         model catalogue, downloads, Core ML runtime
├── Theme/      theme tokens, springs, shared controls
└── UI/         top bar, panel, overlays, start screen, settings
```

The full product spec is in [`docs/feature-design.md`](docs/feature-design.md).
