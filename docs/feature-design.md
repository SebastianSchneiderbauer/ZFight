# ZFight — feature design

Dec 16, 2026 · @Sebastian

## Overview

ZFight (working name) is a lightweight desktop tool. It loads one image and runs two local AI operations on it: background removal and depth-map generation. Every model runs on the user's machine, and no image ever leaves it.

This document covers features and behaviour only. Technology, architecture and the specific models are decided during implementation in Claude Code.

**Target user:** people who need clean cutouts or depth maps for creative and technical work. Examples include compositing, product shots, parallax effects, and depth or displacement textures for game development.

**Platform:** macOS on Apple Silicon only, for now. The baseline machine is an M4 with 16 GB of unified memory. ZFight is non-commercial for now.

**Goals**

- Get a usable cutout or depth map from an image in one click.
- Run fully offline once models are installed.
- Feel light: start fast, use little memory when idle, and install small.
- Look polished, with a UI that can be restyled without touching feature code.

## Product principles

1. **Local only.** The app makes no network calls except model downloads the user approves. After that, it works with no connection.
2. **Lightweight.** It is a real desktop app, not a browser tab. The window opens without loading any model, and a model loads only when a tool first needs it. Initial targets to check during implementation: under 2 s from launch to an interactive window, and near-zero model memory while idle.
3. **Designable.** Every colour, font, spacing value, corner radius and animation timing comes from one theme definition. Changing the look never means changing feature code.
4. **Non-destructive.** The original image is never modified. Every result is a separate output that the user exports explicitly.
5. **One image, few clicks.** The main window shows one image and its results. Each tool is one click with good defaults, and the fine controls stay out of the way until the user opens them.

## Core workflow

Every result is one click away and can be re-tuned before export.

```mermaid
flowchart LR
    Load["Load image<br/>drop, open or paste<br/>original kept as is"] --> Run["Run a tool<br/>remove background<br/>or generate depth"]
    Run --> Preview["Preview<br/>compare and inspect<br/>switch result views"]
    Preview --> Export["Export<br/>PNG, TIFF, clipboard<br/>one file or all"]
    Preview -- tweak --> Adjust["Adjust settings<br/>quality, edges, depth range"]
    Adjust -- re-run if needed --> Run
```

Results are cached per image, so switching between cutout and depth views never re-runs a model. Only changing a model option does; post-processing changes update live.

## Image input

An image can be loaded in four ways. Opening a new image starts a new session, and the app asks first if unexported results would be lost.

- **Drag and drop** onto the window, including the empty start screen.
- **Open dialog** (Cmd+O).
- **Paste** an image from the clipboard (Cmd+V).
- **Open with** in Finder, dropping onto the Dock icon, or a file path passed on the command line.

**Formats:** PNG, JPEG, HEIC, WebP, TIFF and BMP. AVIF comes later.

**Behaviour**

- EXIF orientation is applied, so photos never appear rotated.
- Images are processed in sRGB, and the original file is kept as it is.
- Very large images still load. The app processes them at a reduced working resolution and scales the result back to full size. A notice shows when this happens.
- A recent-files list appears on the start screen, with thumbnails.

## Background removal

One click on **Remove background** produces two outputs: a transparent cutout (RGBA) and the alpha matte on its own as a greyscale image.

**Options**

- **Quality:** Fast, Balanced or Best. Each level maps to a model and working resolution chosen during implementation. Balanced is the default.
- **Edge mode:** Soft matte, which keeps partial transparency in hair and fur, or Hard mask, which is fully opaque or fully transparent.
- **Edge controls:** feather (soften edges), shift (grow or shrink the mask by a few pixels) and threshold (Hard mask only).
- **Subject type (later):** General, Portrait, Product or Illustration, for models tuned to each case.

**Background preview** shows the cutout over a checkerboard, a solid colour, a blurred copy of the original, or an image the user picks. This is a preview only. Exporting with a new background comes later.

**Later**

- Touch-up brushes (Keep and Remove) for fixing the mask by hand, with the model refining around each stroke.
- Edge colour cleanup, which removes the old background's colour fringe from semi-transparent edges.

## Depth map generation

One click on **Generate depth map** produces a greyscale depth map at the original image's resolution. By default, near is white and far is black.

**Options**

- **Quality:** Fast, Balanced or Best, as for background removal. Best may take a minute or more per image in exchange for a better result, and shows an estimated time before it starts.
- **Invert:** switches between near-white and near-black.
- **Range:** a levels-style control that sets the near and far clip points, so the useful depth range fills the whole output.
- **Curve:** gamma or contrast, to spread out detail in the foreground or background.
- **Smoothing:** an edge-preserving blur that removes noise while keeping object boundaries sharp.
- **Subject only:** when a cutout exists, the depth map can be masked by it, so the background becomes black or transparent.

**Preview**

- Greyscale, or a colour map (such as Turbo or Viridis) that makes small depth differences easier to see.
- **Parallax preview:** the image tilts in 3D as the mouse moves, using the depth map. This is how the user judges quality at a glance.

**Later**

- Metric depth in metres, for photos where real distances matter.
- Normal map derived from depth, for game and 3D texture work.
- A 3D mesh view and export (OBJ or glTF).

## Preview and compare

The canvas is the centre of the app. It shows one view at a time and switches between views instantly, because results are cached for the session.

- **Views:** Original, Cutout, Matte and Depth. Views without a result yet show a one-click button to create one.
- **Navigation:** fit to window, 100 %, scroll to zoom around the cursor, and drag to pan.
- **Compare:** a draggable before/after split, side-by-side mode, and holding Space to show the original.
- **Inspector:** hovering shows the pixel's alpha or depth value.
- **Progress:** a running job shows progress on the canvas itself and can be cancelled. The previous result stays visible until the new one is ready.
- **Re-run:** changing a model option (quality, subject type) re-runs the model. Post-processing options (feather, range, curve) update the preview live without re-running it.

## Export

Each output can be exported on its own (Cmd+S exports the current view), or all at once with **Export all** (Cmd+Shift+S). Export always writes new files and never overwrites the original.

| Output | Formats | Default file name |
| --- | --- | --- |
| Cutout | PNG, WebP (with transparency) | `{name}_cutout.png` |
| Matte | PNG 8-bit greyscale | `{name}_matte.png` |
| Depth map | PNG 16-bit, PNG 8-bit, TIFF 16-bit; EXR 32-bit float later | `{name}_depth.png` |
| Depth colour map | PNG 8-bit | `{name}_depth_color.png` |

- The default folder is the source image's folder. The app remembers the last folder and format used.
- The file-name template is editable in settings.
- **Copy to clipboard** copies the current view, with transparency for the cutout.
- **Drag out:** a result can be dragged from the canvas straight into another app or Finder.

## Model management

Models are not bundled with the installer. The first time a tool needs a model, the app asks before downloading it and shows the model's name, size on disk and licence.

- **Downloads** can be resumed, are verified by checksum, and show progress. Cancelling leaves no partial files.
- **Model manager:** a screen listing installed and available models, with size, licence and the tool and quality level each one serves. Models can be deleted from there.
- **Licence flag:** models that allow non-commercial use only are clearly marked. They are allowed while ZFight stays non-commercial.
- **Hardware:** models run on the Apple Silicon GPU or Neural Engine and fall back to CPU. The status bar shows which one a job runs on, and settings can force a choice.
- **Memory:** a model loads on first use and unloads after an idle timeout, set in settings (default 5 minutes).
- **Offline status:** once the needed models are installed, the app never needs a connection, and it says so.

**Loading and unloading**

The user can free model memory at any time without closing the app. This matters on the 16 GB baseline, where models share unified memory with the rest of the system. Unloading never deletes model files; deleting happens only in the model manager.

- **Status indicator:** the status bar shows each loaded model and the memory it uses (RAM or VRAM). Clicking it opens a popover with an Unload button per model.
- **Unload all:** one action in the menu, the status popover and a shortcut (Cmd+Shift+U) unloads every model immediately.
- **During a job:** unloading a model that is running asks to cancel the job first.
- **Idle policy** (settings): unload after a set number of minutes (default 5), unload right after each job, or keep loaded until the app closes.
- **Pin:** a single model can be pinned to stay loaded whatever the idle policy says.
- **Reload:** the next run loads the model again automatically. The canvas shows a short "loading model" state, so the user knows why that run takes longer.

## Installation

ZFight installs, updates and uninstalls like any normal desktop app.

- **Packages:** a .dmg for macOS on Apple Silicon (drag to Applications), signed and notarised for distribution. Other platforms are out of scope for now.
- **Desktop integration:** Dock icon, and "Open With > ZFight" in Finder for supported image formats.
- **Small install:** the package contains no models. Initial target: under 50 MB.
- **Data location:** models, settings and recent files live in the user's Application Support folder. Uninstalling offers to remove downloaded models as well.
- **Updates:** delivered as a new .dmg. The app itself makes no automatic update checks, in line with the local-only principle.

## Look, feel and settings

The app should look like a polished creative tool, not a utility built from stock OS widgets. Every visual decision comes from a theme, so the design can be iterated freely.

**Visual design**

- **Fully custom-styled controls:** buttons, sliders, tabs, menus and dialogs, with no default system look.
- **Design tokens:** colours, typography, spacing, radii, shadows and motion timings live in one theme file. Swapping that file restyles the whole app.
- **Themes:** dark by default, plus light, and a user-selectable accent colour.
- **Layout:** a large central canvas, a slim tool panel and minimal chrome. Optionally a frameless window with a custom title bar.
- **Motion:** animated view transitions, a visible processing effect over the image while a model runs (for example a scan or shimmer), and a short reveal when a result arrives. All motion respects the system's reduced-motion setting.
- **Empty state:** the start screen is a large drop zone with recent files, not a blank window.

**Feedback**

- Short toasts confirm exports and copies.
- Errors say in plain words what failed and offer an action, such as retry, switch to CPU or open the model manager.

**Settings:** theme and accent, default quality per tool, device (Auto, GPU, Neural Engine or CPU), model idle timeout, export folder and file-name template.

**Keyboard shortcuts**

| Action | Shortcut |
| --- | --- |
| Open image | Cmd+O |
| Paste image | Cmd+V |
| Remove background | B |
| Generate depth map | D |
| Switch view (Original, Cutout, Matte, Depth) | 1 to 4 |
| Show original while held | Space |
| Fit to window / 100 % | Cmd+0 / Cmd+1 |
| Export current view | Cmd+S |
| Export all | Cmd+Shift+S |
| Copy current view | Cmd+C |

Every control can be reached by keyboard, and text meets WCAG AA contrast in both themes.

## Release scope

The MVP is one image in, a cutout and a depth map out, in a window that already looks finished. Everything marked "later" in the sections above waits until the MVP feels solid.

**MVP**

- Image input: drag and drop, open dialog, paste, PNG, JPEG, HEIC and WebP.
- Background removal with quality levels, soft or hard edges, feather and shift.
- Depth map with quality levels, invert, range, curve and subject-only masking.
- Canvas with views, zoom, before/after split and progress with cancel.
- Parallax preview of the depth map.
- Export of every output, Export all, and copy to clipboard.
- Installable macOS app (.dmg), with model download on first use, the model manager and unload controls.
- Themed custom UI with dark and light themes and the motion described above.

**Later**

- Touch-up brushes and edge colour cleanup for cutouts.
- Subject-type presets.
- Exporting with a replaced background.
- Metric depth, normal maps, a 3D mesh view and EXR export.
- AVIF input, and batch processing of several images or a whole folder.
- Drag-out of results.

**Non-goals**

- Cloud processing or accounts of any kind.
- General photo editing (crop, colour correction, retouching).
- Video processing.
- Generative features such as inpainting or upscaling.

## Decisions

These product decisions are settled and apply throughout this document.

| Topic | Decision |
| --- | --- |
| Name | ZFight, as the working name |
| Platforms | macOS on Apple Silicon only, for now |
| Commercial use | Non-commercial for now, so models licensed for non-commercial use only are allowed |
| Baseline hardware | Apple M4 with 16 GB unified memory |
| Slow Best quality | Allowed: Best may trade speed for better results |
| Bundled starter model | None: every model is downloaded on first use |
| Batch processing | Out of the MVP, planned for later |
