# Polish pass for ZFight

## Context

ZFight is a native macOS app: SwiftUI + Core ML, built as a Swift package (no Xcode project). It loads one
image and produces a background-removal cutout, a matte, and a depth map, all locally. The product spec is
`docs/feature-design.md`. All features work. This task is polish only: no new features, no behaviour changes
beyond what is listed.

### Build and run

```bash
swift build                 # debug build
swift test                  # Swift Testing, 9 tests; all must pass
scripts/build_app.sh        # release build to dist/ZFight.app (ad-hoc signed)
open dist/ZFight.app
```

- The machine has Command Line Tools only, no Xcode. The SwiftUI `@State` macro plugin is missing there,
  so the code uses `@ViewState` (`typealias ViewState = SwiftUI.State`, at the end of
  `Sources/ZFight/Theme/Components.swift`). Never write `@State`.
- There is no `metal` compiler. The parallax shader is MSL compiled at runtime in
  `Canvas/ParallaxRenderer.swift`; keep it that way.
- `swift test` sometimes fails with "plugin for module 'TestingMacros' not found". This is a local
  toolchain quirk, not a code error; run it again.

### Code map (`Sources/ZFight/`)

| Area | Files |
| --- | --- |
| Design tokens (colours, type, spacing, radii, motion) | `Resources/theme.json`, `Theme/Theme.swift` |
| Springs and motion helpers | `Theme/Motion.swift` |
| Shared controls (buttons, segmented control, `ChipMenu`, sliders, toggles, shake/hop/breathe) | `Theme/Components.swift` |
| App state and actions (run, export, copy, confirm dialogs, toasts) | `App/AppModel.swift` |
| Window, menus, shortcuts | `App/ZFightApp.swift` |
| Metal canvas (zoom/pan camera, compare modes, transitions) | `Canvas/` |
| Top bar, side panel, overlays, start screen, settings | `UI/` |
| Image processing and export | `Core/Processing.swift`, `Core/Exporter.swift` |

## Design rules (these apply to every change)

Use the `apple-design` skill for all of this work and run its "before saying done" checklist. The rules
below are how it applies to this project.

- **Motion:** use only the three springs in `Motion` (`snap` ~150 ms, `base` ~250 ms, `spatial`
  ~400 ms). Don't tune timing per component.
- **Nothing pops:**
  - Things enter from where they belong and leave the same way (`Motion.presence`).
  - Selections glide.
  - Menus and popovers open out of their trigger and close back into it.
  - Every animation can be reversed mid-way without a jump.
- **Animate only position, scale and opacity.**
- **Reduce motion:** when it is on, movement becomes a short fade. `Motion.reduce` is already wired in;
  respect it in everything new.
- **Colours and spacing come only from `theme.json` / `Theme`.** No hard-coded colours.
- **One accent colour,** only for what is primary, focused or running. Each view has one primary action.
- **Input is never blocked** while something animates.
- **Labels are short, plain and in sentence case,** and say what happens. The code uses British
  spelling ("Colour"); keep it.

## Tasks

### 1. Custom menus instead of system popovers

The quality chip (`ChipMenu` in `Theme/Components.swift`) and the Compare button (`CompareButton` in
`UI/TopBar.swift`) use SwiftUI `.popover`, which draws the system popover with its arrow. Replace both with
one themed menu component:

- Surface, radius and shadow come from the theme. It is anchored to its trigger and scales and fades
  from the trigger's edge on `base`, closing back into it.
- It closes on Esc, on a click outside, and on choosing an item.
- It works with the keyboard: arrow keys move the highlight (a gliding highlight), Return chooses.
- It is drawn above the canvas and the side panel and is not clipped by either.
- VoiceOver reads it as a menu with its items.

### 2. Confirmation dialogs belong to the window that asked

`AppModel` shows confirmations (e.g. delete a model, delete all models, unload while busy) through
`ConfirmDialog`, which is only drawn in the main window (`UI/MainView.swift`). When an action is
triggered from the Settings window (`UI/SettingsView.swift`, Models tab), the dialog appears in the
main window, or not visibly at all. Make the dialog appear in the window where the action started, with
the same look and motion, and keep focus there.

### 3. Panel section switch overlaps

In `UI/ToolPanel.swift`, switching between the Cutout/Matte and Depth views swaps the panel section with
an `.id(...)` transition. During the swap both sections are visible on top of each other for a moment.
Make the old section fade out quickly while the new one comes in from slightly below on `base`, with no
moment where both are readable at once. Reduced motion: a plain crossfade.

### 4. Walk through every flow I have not checked

Test each of these in the running app, then fix every pop, cut, layout jump, clipped label or wrong
colour you find:

- **Parallax:** P, or the toggle in the Depth panel. It needs a depth map. Esc leaves parallax.
- **Compare:** side by side (⇧\) and split (\), including dragging the split divider, zoomed in and out.
- **Light theme and other accents:** Settings › General. Every surface must stay readable; the change
  should fade, not cut.
- **Reduce motion:** System Settings › Accessibility › Display › Reduce motion. Everything must still
  work, as short fades.
- **Settings window:** all four tabs. In the Models tab, try a model's download, cancel, resume and
  delete states. Downloading needs network, so ask before downloading anything over 100 MB.
- **Unloading:** the status chip bottom-left lists loaded models (pin and unload); also try Models ›
  Unload all (⇧⌘U), both while idle and while a model runs.
- **Export:**
  - ⌘S (current view) and ⇧⌘S (all results).
  - Files must never overwrite an existing one. The app adds " 2", " 3" to the name instead.
  - Cutouts must keep transparency, and 16-bit depth must open correctly in Preview.
- **Window sizes:** the minimum size (760×520) and full screen. Nothing may overlap or truncate badly.

Use any local photo (there are no test images in the repo). The `.heic`, `.jpg` and `.png` formats must all load.

## Done when

- [ ] Tasks 1–3 are implemented and every problem found in task 4 is fixed, or listed with a reason
      if it can't be fixed.
- [ ] `swift build` shows no warnings in changed files, `swift test` passes, and
      `scripts/build_app.sh` succeeds.
- [ ] No `@State`, no hard-coded colours, no new animation timings outside `Motion`.
- [ ] Work is committed in small, focused commits on `main`. Commit messages must **not** contain a
      `Co-Authored-By` line. Do not push.
- [ ] A final summary lists:
  - what changed;
  - what you tested in the app and how;
  - anything left open;
  - which motions to look at and how to trigger them.
