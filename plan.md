# Lens: Initial Implementation Plan

Status: draft for review. Nothing below is implemented yet.

## Decisions carried over

- **Language/stack:** Swift, AVFoundation (capture), Metal (per-frame work), AppKit/SwiftUI shell. macOS only, native facilities wherever possible.
- **Native-first:** Apple's Vision framework (e.g. `VNDetectDocumentSegmentationRequest`, `VNDetectTextRectanglesRequest`, `VNDetectRectanglesRequest`) and Accelerate/Core Image are preferred over OpenCV. OpenCV (as a small C++ module) is a fallback only if a step cannot be done natively, and is decided per-step, not up front.
- **Pipeline:** GPU-first. Metal shaders do rotate/invert/binarize/dewarp. Page analysis runs asynchronously on a downscaled frame and publishes its latest result; the display never waits for it.
- **Content:** printed text, maths and images; handwriting is rare and ignored. This matters for binarize: images and maths must not be destroyed (see commit 6).
- **Future:** snapshot support. The architecture keeps a clean "processed frame" output so a snapshot is a small addition (see "Designed-in extension points").

## Keyboard controls

The right hand is on the book, so all controls are single left-hand keys, no modifiers, drawn from `1-4`, `q-r`, `a-f`, `z-c`.

| Key | Action |
|---|---|
| `1` | Toggle rotate 180° (neutral mode on/off) |
| `2` | Toggle invert colours |
| `3` | Toggle binarize |
| `4` | Toggle rectify |
| `q` | Toggle dewarp |
| `w` | Cycle camera (next device) |
| `e` | Toggle debug overlay (page mask, quad, mesh) |
| `r` | Reset all options to defaults |
| `a` | Rectify: nudge angle −5° (manual trim) |
| `s` | Rectify: nudge angle +5° (manual trim) |
| `d` | Binarize: threshold more aggressive (darker) |
| `f` | Binarize: threshold less aggressive (lighter) |
| `z` | Toggle auto-focus lock / re-trigger focus (if camera supports it) |
| `x` | Reserved: snapshot (later) |
| `c` | Toggle fullscreen |

Notes:
- Keys are handled in one `KeyBindings` table so the mapping is a single file to edit. Letters are matched by physical key position (key code), so they do not move if the keyboard layout changes.
- A small transient on-screen label shows the new state after each keypress (e.g. "Binarize: on"), since the user's attention is on the book.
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

### 4. Page analysis: quad detection (async)
- `PageAnalyzer`: runs on a background queue on a downscaled copy (~640 px wide), at a throttled rate (~10 Hz), always dropping stale frames.
- First detector: Vision `VNDetectDocumentSegmentationRequest` (native, gives a page quad). Fall back to `VNDetectRectanglesRequest` if it proves unreliable on open books.
- Produces `PageModel { quad, confidence, timestamp }`. Temporal smoothing (exponential filter on corners with jump rejection) so it does not flicker.
- Debug overlay (`e`) draws the quad over the live image.
- **Done when:** with a book open, the overlay quad tracks the page stably; unit tests cover the smoothing filter and the geometry helpers.
- **Review point:** this is the main risk to the plan. If Vision does not handle a curved open-book page acceptably, the focus-weighted hybrid mask (commit 5) is promoted from refinement to primary.

### 5. Focus-weighted page mask
- Compute a per-tile sharpness map (Laplacian variance, via Metal Performance Shaders or Accelerate) on the downscaled frame.
- Combine with brightness and the commit-4 quad into a soft **page mask**, favouring the sharpest connected region (handles "page most in focus", ignores the other half of the book and the desk).
- Mask is a texture usable by shaders; debug overlay can show it.
- **Done when:** the mask follows the in-focus page and excludes the desk, hands and the out-of-focus facing page.

### 6. Binarize
- Shader pipeline: illumination flattening (divide by heavily blurred background estimate), then local adaptive threshold (Sauvola-style).
- **Images and maths:** apply a pure two-level threshold only on text-like regions; in regions classified as image (low edge-density-to-area, large smooth tonal areas), fall back to flattened greyscale rather than hard black/white. Region classification is coarse (tile-based) and runs in the analyzer. Mask-outside-page rendered mid-grey.
- Keys `3`, `d`, `f`.
- **Done when:** text pages binarize cleanly under uneven lighting; a photo on a page remains recognisable rather than turning to blobs.
- **Review point:** the image-vs-text heuristic is the part most likely to need tuning on real pages.

### 7. Rectify
- Estimate dominant text-line angle from the page area using Vision `VNDetectTextRectanglesRequest` (or a projection-profile search on the flattened image); estimate page-edge angle from the quad.
- Combine: text angle when enough text is detected, otherwise edge angle.
- Final rotation = 180° neutral + correction, clamped to 130–230° total. Low-pass filtered with hysteresis so the image does not jitter, and a manual trim from `a` / `s`.
- Rotation applied in the existing shader; the rotation is about the page centre, fitted to the window.
- Key `4`.
- **Done when:** a page rotated on the desk is brought upright within a few degrees, smoothly.

### 8. Dewarp, stage 1: perspective
- Compute a homography from the smoothed quad to an upright rectangle; render with it in the shader. Gives a flat-looking rectangle for the perspective component only.
- Output aspect ratio estimated from the quad (with a sane default of A5-ish book page).
- Key `q`.
- **Done when:** a page photographed at an angle appears as a rectangle; tests cover homography maths.

### 9. Dewarp, stage 2: cylindrical curl
- Fit a curve to the page's top and bottom boundaries within the quad (e.g. polyline from edge detection along the boundary, smoothed quadratic or cubic fit).
- Build a coarse mesh (e.g. 24 × 32) mapping output page coordinates to source coordinates under the cylindrical model; render as a Metal vertex mesh (mesh warp is cheap on the GPU).
- Mesh updates are smoothed over time; falls back to stage-1 homography if the fit confidence is low.
- **Done when:** a visibly curved page is flattened without obvious distortion of straight text lines; debug overlay shows the mesh.
- **Review point:** if a pure cylinder is insufficient, stage 3 (text-line mesh refinement) becomes a follow-up commit rather than part of this series.

### 10. Performance, settings, polish
- Profile with Instruments; ensure analysis never blocks the render loop; verify a stable frame rate with all effects enabled.
- Persist all settings. Handle camera permission denied, no camera, and camera lost with clear on-screen messages.
- Window/fullscreen behaviour (`c`), cursor hiding when idle.
- **Done when:** all effects on at a steady frame rate on the target Mac; README updated with controls and usage.

## Designed-in extension points

- **Snapshot (later):** the renderer draws into an offscreen texture and then to the screen. Snapshot reads back that processed texture and writes a PNG/PDF (key `x` already reserved). No pipeline change needed.
- **Higher-quality dewarp / ML:** the dewarp stage takes a `Mesh` in and renders it; a different mesh producer (text-line based, or a Core ML model) can replace the cylindrical fit without touching the renderer.
- **Detector swap:** `PageAnalyzer` exposes only `PageModel`, so Vision can be replaced or supplemented (commit 5 already does this) without affecting rendering.

## Testing approach

- Unit tests (`LensCoreTests`) for geometry, smoothing filters, angle clamping, key binding table and settings round-trip.
- Visual verification for the rest, using a recorded sample clip so analysis and rendering can be exercised without the camera. I will add a small "play from file" input in commit 4 for this, which is also useful for tuning thresholds repeatably.

## Risks and open items

1. **Page detection on a curved open book** (commit 4/5): the biggest unknown; the hybrid mask is the planned mitigation.
2. **Image/maths handling in binarize** (commit 6): heuristic needs real examples to tune. Having a few sample pages (maths-heavy, photo-heavy) would help.
3. **Camera focus:** webcams with fixed focus will limit the "most in focus" logic; manual-focus support depends on the device. `z` is a best-effort control.
4. **App bundle:** camera permission needs a bundle with an Info.plist; commit 2 adds a small build script for this, so `swift run` alone may not grant camera access.

## Questions for review

- Are the key assignments above acceptable, or do you want different groupings (e.g. keep `r` for something other than reset)?
- Is it OK to skip OpenCV entirely unless a step proves impossible natively?
- Can you supply a short sample recording or a few photos of typical pages (text, maths, images) for tuning?
