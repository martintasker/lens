# Lens: Initial Implementation Plan

Status: commits 1-6 are done (skeleton, camera, rotate/invert/keys, raw snapshot on `x`, app icon, maximized window, page analysis, spread geometry, page selection and framing). Commits 7 (focus and Auto), 8 (binarize), 10 (rectify), 11-12 (dewarp) and the page zoom (f / c) with its reading hint are done too; 9 (page-turn robustness) and 13 are still plans.

Deviations from the plan so far (details in the commit messages):
- **Detector:** Vision's document segmentation is not used. On open spreads it returned skewed or degenerate quads, so the primary detector is a saturation-based paper mask (cream page vs tan desk and skin) -> largest component -> convex hull -> max-area quad. All in pure Swift, unit-checked.
- **Build:** plain `swiftc` via `build.sh` (no SwiftPM or XCTest with the installed tools).
- **Partly visible pages:** framing shows the visible part (the region is clamped to the frame). Completing the page quad beyond the frame (from visible edges and learned aspect) is deferred to the dewarp commits, where it matters.
- **Known limitation:** a coloured cover (raw1) defeats the saturation mask, because auto-exposure washes the desk out to paper-like. Not handled yet. Revised after the first raw samples and the page-selection requirement (see "Page selection").

## Decisions carried over

- **Language/stack:** Swift, AVFoundation (capture), Metal (per-frame work), AppKit/SwiftUI shell. macOS only, native facilities wherever possible.
- **Native-first:** Apple's Vision framework (e.g. `VNDetectDocumentSegmentationRequest`, `VNDetectTextRectanglesRequest`, `VNDetectRectanglesRequest`) and Accelerate/Core Image are preferred over OpenCV. OpenCV (as a small C++ module) is a fallback only if a step cannot be done natively, and is decided per-step, not up front.
- **Pipeline:** GPU-first. Metal shaders do rotate/invert/binarize/dewarp. Page analysis runs asynchronously on a downscaled frame and publishes its latest result; the display never waits for it.
- **Content:** printed text, maths and images; handwriting is rare and ignored. This matters for binarize: images and maths must not be destroyed (see commit 6).
- **Future:** snapshot support. The architecture keeps a clean "processed frame" output so a snapshot is a small addition (see "Designed-in extension points").

## Keyboard controls

The right hand is on the book, so all controls are single left-hand keys, no modifiers, drawn from `1-4`, `q-r`, `a-f`, `z-c`.
The **home row (`a s d f`) is reserved for page selection**, the control used most often. Everything else is set-and-forget.

| Key | Action |
|---|---|
| `a` | **Page: Left** (reader's left page; returns to the whole page) |
| `s` | **Page: Both** (whole spread; returns to the whole page) |
| `d` | **Page: Right** (reader's right page; returns to the whole page) |
| `f` | **Scroll up** through the page at full width (from the whole page: jump to the top) |
| `c` | **Scroll down** (from the whole page: jump to the bottom) |
| `z` | **Page: Auto** (follow whichever page is most in focus; holds still while scrolled) |
| `1` | Toggle rotate 180° (neutral mode on/off) |
| `2` | Toggle invert colours |
| `3` | Toggle binarize |
| `4` | Toggle rectify |
| `q` | Toggle dewarp |
| `w` | Cycle camera (next device) |
| `e` | Toggle debug overlay (page quads, gutter, scores, angles) |
| `r` | Reset all options to defaults |
| `x` | Snapshot (raw frame) |
| arrow keys | Reserved for fine zoom and scroll (later) |
| Ctrl-Cmd-F | Full screen (View menu; the window's green button also works) |

Notes:
- "Left" and "right" are in the **reader's** frame, i.e. after the 180° turn. In the raw camera image the reader's left page is on the image's right.
- The manual rectify-trim and binarize-threshold keys from the first draft are dropped: they were tuning aids, not primary controls, and the home row is now taken. They can return as a debug-overlay feature or config values.
- Keys are handled in one `KeyBindings` table so the mapping is a single file to edit. Letters are matched by physical key position, so they do not move if the keyboard layout changes.
- A small transient on-screen label shows the new state after each keypress (e.g. "Page: Left").
- The camera picker is `w` (cycle) plus a menu bar item listing all cameras for direct selection.

## Project layout

Swift Package with an app target, so it builds from the command line and opens in Xcode.

```
Package.swift
Sources/
  LensCore/            # pure logic, unit-testable, no UI
    Settings.swift     # option state + persistence (UserDefaults)
    KeyBindings.swift
    Geometry.swift     # quad, homography, angle helpers
    PageAnalyzer.swift # async analysis -> PageModel
    PageModel.swift
  LensCapture/
    CameraManager.swift   # AVCaptureSession, device list, selection
  LensRender/
    Renderer.swift        # MTKView delegate, pipeline orchestration
    Shaders.metal
  LensApp/
    main.swift / App.swift
    MainWindow.swift
    Overlay.swift
Tests/
  LensCoreTests/
```

## Page selection (new primary feature)

Typical frame (see the raw samples): a two-page spread, one page awkwardly curved and the other fairly flat, sometimes the other way round. The reader wants to look at **one** page at a time, filling the window, even when that page is not entirely in view.

Modes (`Settings.pageTarget`): `left`, `both`, `right`, `auto`. Default `auto`.

- **Both:** the whole spread, as in the original requirements (rectify/dewarp apply to the spread).
- **Left / Right:** the selected page's region fills the window, in its own right-way-up, rectified and dewarped geometry. Switching animates smoothly (~200 ms ease) between regions so the change is not jarring.
- **Auto:** the page most in focus (the original requirement), with hysteresis so it does not flip on small focus changes. Needs the focus map (commit 7); until then it behaves as Both.
- **Partly visible page:** if the selected page is cut off by the frame edge, its quad is completed from the visible edges, the gutter and the page aspect ratio learned while the whole page was visible. If nothing can be inferred, fall back to the visible part.
- **Single-page cases** (cover, last page, title page): no gutter found, so Left/Right/Both all show the one visible page.
- Everything downstream (binarize mask, rectify angle, dewarp mesh) is computed for the **selected** page region, not the spread. This is why selection comes before them in the commit order.
- Analysis runs in the reader's orientation (frame turned 180° first), so left/right and text direction need no special-casing.

## Page-turn robustness (new requirement)

During a turn the frame contains hands, a lifted and curling leaf, motion blur and shifting quads. These states must not reach the display as flicker or wild warps. Principle: **hold the last good page model through chaos, resume after calm.**

- Cheap gating from the start (commit 4): jump rejection and hysteresis on the quad.
- Dedicated handling (commit 9): frame-difference energy, quad confidence drop, and hand overlap (Vision hand-pose detection) mark a frame "unstable". The last good `PageModel` stays in force until the scene has been stable for a short time (~0.3 s). The live video keeps showing under the held transform.
- Needs sample frames of turns; see Questions.

## Commit series

Each commit builds, runs, and is independently reviewable. Tests are added where logic is non-visual.

### 1. Project skeleton
- `Package.swift`, targets above (empty stubs), a window that opens and shows a solid colour via `MTKView`.
- `.gitignore`, short build/run instructions appended to README.
- **Done when:** `swift build && swift run` opens a window.

### 2. Camera capture and selection
- `CameraManager`: enumerate devices (`AVCaptureDevice.DiscoverySession`), request camera permission, start/stop session, deliver `CVPixelBuffer`s on a dedicated queue.
- Handle device hot-plug and disconnect.
- Persist last-used camera ID; fall back gracefully if absent.
- Menu bar "Camera" menu plus `w` to cycle.
- Add Info.plist usage string (`NSCameraUsageDescription`) via a bundling script, since camera permission requires an app bundle.
- **Done when:** live camera image appears in the window; switching cameras works.

### 3. Metal renderer with neutral mode and invert
- `Renderer`: converts the pixel buffer to a Metal texture (`CVMetalTextureCache`, zero-copy), draws a full-window quad with aspect-correct fit.
- Shader uniforms: rotation (0/180°), invert flag.
- `Settings` + `KeyBindings`: keys `1`, `2`, `r`, `c`; on-screen state labels.
- **Done when:** `1` flips the image, `2` inverts it, at full frame rate.

### 4. Page analysis: spread/page quad detection (async) [done]
- `PageAnalyzer`: runs on a background queue on a downscaled copy (~640 px wide) already turned to the reader's orientation, throttled to ~10 Hz, always dropping stale frames.
- First detector: Vision `VNDetectDocumentSegmentationRequest`, with `VNDetectRectanglesRequest` as fallback. Note the desk in the samples is light tan, so page/desk contrast is modest; this is a real test of Vision.
- Produces `PageModel { quad, confidence, timestamp }`. Temporal smoothing (exponential filter on corners) with jump rejection, so single bad frames are ignored.
- **Image-file input** (`./build.sh run --input samples/raw3.png`): feeds a still through the same pipeline, so detection can be tuned repeatably against the raw samples without the camera.
- Debug overlay (`e`) draws the quad.
- **Done when:** on the six raw samples the quad covers the spread (or the visible page) stably; unit checks cover the smoothing filter and geometry helpers.
- **Review point:** if Vision cannot cope, the focus/brightness hybrid mask (commit 7) is promoted to primary.

### 5. Spread geometry: gutter and per-page quads [done]
- Find the spine/gutter within the spread (the dark crease where the two page blocks meet; roughly vertical in reader's frame, but allow tilt) and split the spread into left and right page regions.
- Each page gets its own quad, which may extend beyond the frame; confidence per page.
- Learn and remember the page aspect ratio while a whole page is visible, for completing cut-off pages.
- Handle single-page frames (cover, no gutter): one page, reported as both left and right.
- Debug overlay shows gutter and both quads.
- **Done when:** on the samples both pages are found and labelled correctly, including the thick page-block edge not being mistaken for page.
- **Review point:** curl at the gutter makes this the second-riskiest step; the left page in the samples is the hard case.

### 6. Page selection and framing (keys a / s / d / f) [done]
- `Settings.pageTarget` (`left`, `both`, `right`, `auto`), persisted; the four home-row keys; toast "Page: Left" etc. `KeyBindings` table updated, the old trim/threshold keys removed.
- Renderer takes a **view transform** (source region of interest to window) and eases between regions. First version is a plain crop/zoom of the selected page's quad bounding box (rotation and dewarp come later), aspect-fit with margins.
- Partial-page completion as described above.
- Auto behaves as Both until commit 7.
- **Done when:** on a live spread, `a`/`d` fill the window with that page and `s` shows both, smoothly, with no jitter.
- This commit also creates the **view-transform stage that zoom and scroll will later use** (see roadmap).

### 7. Focus score and Auto mode [done]
- Built as: per-page sharpness score (mean of the strongest 10% of Laplacian responses in the page quad, divided by mean brightness); `AutoPageSelector` switches only when the other page is >1.3x sharper for 0.7 s. The soft page-mask texture moved into commit 8, where it is first used.
- Original plan text:
- Per-tile sharpness map (Laplacian variance, via Accelerate or Metal Performance Shaders) on the downscaled frame, combined with brightness and the page quads into a soft **page mask** texture.
- `auto` selects the sharper page with hysteresis (needs to be sharper by a margin, for a short time) to avoid flipping.
- **Done when:** mask follows the in-focus page and excludes desk, hands and the loose papers; `f` follows the sharper page.

### 8. Binarize [done]
- Built as: the analyzer publishes a 160x90 RGBA map in the reader's frame (R page mask with holes filled, G local paper level from the 85th percentile of 8-px blocks, B photo-likeness). The shader divides brightness by the paper level and thresholds (default 0.78, narrow smoothstep); outside the selected page is mid-grey; photo-like blocks keep flattened greyscale. Photo detection needs mid-tones against the *surrounding* paper plus texture (smooth shadow is not a photo). Not yet verified on a real photo page: none in the samples.
- Original plan text:
- Shader pipeline: illumination flattening (divide by a heavily blurred background estimate), then a local adaptive threshold (Sauvola-style), applied inside the selected page's mask; outside the page rendered mid-grey.
- **Images and maths:** hard black/white only in text-like regions. Tiles classified as image (smooth tonal areas, low edge-density-to-area) stay flattened greyscale. The samples already include figures (raw3-raw5), though no maths-heavy page yet.
- Key `3`.
- **Done when:** text pages binarize cleanly under uneven lighting; a figure remains recognisable rather than turning to blobs.
- **Review point:** the image-vs-text heuristic will need tuning on real pages.

### 9. Page-turn robustness
- Instability detector (frame-difference energy, quad confidence, quad jump, hand overlap via Vision hand pose) with hold-last-good-model and a calm period before resuming (see "Page-turn robustness").
- Debug overlay shows stable/held state.
- **Done when:** replaying recorded turns, the display neither flickers nor jumps wildly, and it re-locks to the new spread within about half a second of the page settling.
- Requires turn sample frames (or a short clip) to tune; see Questions.

### 10. Rectify [done, built before 9]
- Built as: per-page rotation from text lines (projection profile of ink points inside the page quad shrunk 10%, soft 1.5-px bins, search +/-50 degrees) with the page outline as a sanity check (text must agree within 12 degrees, else the outline wins; estimates at the search limit are rejected). Smoothed over time; the view region is now a rotated rectangle (`ViewRegion`, height units) eased by `RegionAnimator` with a half-degree deadband. Key 4 toggles. Measured: within ~0.5 degrees up to +/-10; under-reads by 3-5 degrees at 15-20 on spun test frames (partly cropped). Curl and perspective are untouched (dewarp).
- Original plan text:
- Dominant text-line angle from the selected page (Vision `VNDetectTextRectanglesRequest`, or a projection-profile search on the flattened image), and page-edge angle from the page quad; text angle when enough text is detected, otherwise edge angle.
- Final rotation = 180° neutral + correction, clamped to 130-230° total, low-pass filtered with hysteresis.
- Key `4`.
- **Done when:** a page rotated on the desk is brought upright within a few degrees, smoothly.

### 11-12. Dewarp [done, as one piece; see below]
- Built as: each page gets a 24x32 flattening mesh (`DewarpMesh`) mapping a flat page rectangle to positions in the camera frame; the shader looks every screen pixel up in it (RG32Float texture, manual bilinear read) and samples the camera image there, so binarize, rectify-free framing, scroll stops and the reading hint all work in flat-page space. **Primary method follows the text:** local line direction is measured in a 5x7 grid of windows (projection profile), fitted with a quadratic direction field (`OrientationField`), and the mesh is built by tracing a column down the page then rows along the lines (so lines come out straight and parallel however the page curls), with row lengths from a robust line fit to how far each row runs to each page edge, and the column sheared to match the gutter (a true straight vertical edge). **Fallback:** where there is too little text to fit a field (blank, table, diagram pages) a Coons patch from the page outline (its four sides, arclength-parameterised; used with the straight-sided perspective case too). Both pages of a spread share one flat size (undoing foreshortening of the nearer-looking page); in Both mode the two meshes sit side by side. Analysis ~31 ms per frame. Key `q`. Not done / known limits: foreshortening along rows is not corrected beyond the shared page size; where a page's outer edge is cut off by the frame the left margin can still slant (perspective can't be corrected without an edge to straighten); the outline fallback is noticeably weaker (lines can stay tilted); the debug overlay hides its outlines while flattened.
- Original plan text for stage 1 / 2:
### 11. Dewarp, stage 1: perspective
- Homography from the selected page's quad to an upright rectangle, rendered in the shader. Output aspect from the learned page aspect ratio.
- Key `q`.
- **Done when:** a page photographed at an angle appears as a rectangle; unit checks cover the homography maths.

### 12. Dewarp, stage 2: cylindrical curl
- Fit a curve to the page's top and bottom boundaries, build a coarse mesh (e.g. 24 x 32) under a cylindrical model, render as a Metal vertex mesh; mesh updates smoothed over time; falls back to stage 1 on low confidence.
- The curved left page next to the gutter is the main test case.
- **Done when:** a visibly curved page is flattened without obvious distortion of straight text lines; overlay shows the mesh.
- **Review point:** if a pure cylinder is insufficient, a text-line mesh refinement becomes a follow-up commit.

### 13. Performance, settings, polish
- Profile with Instruments; analysis never blocks the render loop; stable frame rate with all effects on.
- Camera permission denied, no camera, camera lost: clear on-screen messages.
- Cursor hiding when idle; README updated with controls and usage.

## Roadmap beyond the initial series

- **Page zoom (done):** `f` / `c` step through the page at full width (stops overlap by a fifth, so no line is skipped; the number of stops follows from the window and page shapes; one stop means the page already fits). `a` / `s` / `d` / `z` return to the whole page. Auto holds still while scrolled. After each scroll step the content that was already on screen is washed out toward the paper colour for ~2.5 s (1.2 s hold, 1.3 s fade), with a soft edge towards the old view's limit, so reading is easy to resume; it is anchored to the page, so it stays on the same words as the view glides (`ReadingHint`). Fine zoom and scroll on the arrow keys is still open.

- **Zoom and scroll (arrow keys):** an extra pan/zoom applied on top of the page-framing view transform from commit 6. Arrows are on the right of the keyboard, which the user accepts for this occasional use. Open design questions for when it is built: zoom around the page centre or the pointer-less "reading position"; whether panning is clamped to the selected page; whether zoom resets when the page target changes.
- **Snapshot of the processed view** (the raw-frame snapshot on `x` is done).
- **Video recording** of raw frames for tuning, if stills prove insufficient.
- **Text-line mesh dewarp** or a Core ML model, if the cylindrical model is not good enough.

## Designed-in extension points

- **Processed-view snapshot (later):** the renderer draws into an offscreen texture and then to the screen; a snapshot reads that back. Raw-frame snapshot (`x`) is already done.
- **Zoom/scroll:** a view-transform stage (introduced in commit 6) sits between page framing and the screen; arrow keys just edit its pan/zoom.
- **Higher-quality dewarp / ML:** the dewarp stage takes a `Mesh` in and renders it; a different mesh producer (text-line based, or a Core ML model) can replace the cylindrical fit without touching the renderer.
- **Detector swap:** `PageAnalyzer` exposes only `PageModel`, so Vision can be replaced or supplemented (commit 5 already does this) without affecting rendering.

## Testing approach

- Unit tests (`LensCoreTests`) for geometry, smoothing filters, angle clamping, key binding table and settings round-trip.
- Visual verification for the rest, using the raw sample frames in `samples/` (git-ignored), fed through an image-file input added in commit 4, so analysis and rendering can be exercised without the camera and thresholds tuned repeatably.

## Risks and open items

1. **Page detection on a curved open book** (commits 4-5): the biggest unknown; the light desk gives modest contrast. The hybrid mask is the planned mitigation. Finding the gutter on the curled page is the second-riskiest step.
2. **Image/maths handling in binarize** (commit 8): heuristic needs real examples to tune. Having a few sample pages (maths-heavy, photo-heavy) would help.
3. **Camera focus:** webcams with fixed focus will limit the "most in focus" logic; manual-focus support depends on the device. `z` is a best-effort control.
4. **App bundle:** camera permission needs a bundle with an Info.plist; commit 2 adds a small build script for this, so `swift run` alone may not grant camera access.

## Questions for review

- Is the home-row layout right (`a` Left, `s` Both, `d` Right, `f` Auto), and is it OK to drop the manual trim/threshold keys?
- For page-turn tuning I would like a few raw frames of: a page mid-turn (hand lifting, leaf curling), a hand covering part of a page, the moment just after a turn while still settling, and ideally a short clip.
- Also useful: a spread where the right page is the curved one (the mirror of the current samples), a page partly out of frame, and a maths-heavy page.
