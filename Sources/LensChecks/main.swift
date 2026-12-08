import Foundation

var failures = 0
func check(_ cond: Bool, _ what: String, line: Int = #line) {
    if !cond { failures += 1; print("FAIL (line \(line)): \(what)") }
}

// Settings
var s = Settings()
check(s.rotate180 && !s.invert, "defaults: neutral rotate on, invert off")
check(s.apply(.toggleInvert) == "Invert: on" && s.invert, "toggle invert")
check(s.apply(.toggleRotate180) == "Rotate 180°: off" && !s.rotate180, "toggle rotate")
check(s.apply(.cycleCamera) == nil, "non-setting action returns nil")
let saved = s.dictionary
check(Settings(dictionary: saved) == s, "persistence round-trip")
check(Settings(dictionary: [:]) == Settings.defaults, "empty dictionary gives defaults")
check(Settings(dictionary: ["rotate180": true, "invert": false]) == Settings.defaults, "old saved settings still load")
check(Settings.defaults.pageTarget == .auto, "page target defaults to auto")
var ps = Settings()
check(ps.apply(.pageLeft) == "Page: Left" && ps.pageTarget == .left, "page left")
check(ps.apply(.pageRight) == "Page: Right" && ps.pageTarget == .right, "page right")
check(ps.apply(.pageBoth) == "Page: Both" && ps.pageTarget == .both, "page both")
check(Settings(dictionary: ps.dictionary).pageTarget == .both, "page target persists")
check(ps.apply(.pageAuto) == "Page: Auto" && ps.pageTarget == .auto, "page auto")
check(Settings(dictionary: ["pageTarget": "nonsense"]).pageTarget == .auto, "bad saved page target falls back")
_ = s.apply(.reset)
check(s == Settings.defaults, "reset restores defaults")

check(s.apply(.toggleDebug) == "Debug overlay: on" && s.debugOverlay, "toggle debug overlay")
check(Settings(dictionary: s.dictionary).debugOverlay, "debug overlay persists")

check(KeyBindings.action(forKeyCode: 0) == .pageLeft && KeyBindings.action(forKeyCode: 1) == .pageBoth
      && KeyBindings.action(forKeyCode: 2) == .pageRight && KeyBindings.action(forKeyCode: 6) == .pageAuto,
      "a / s / d / z choose the page")
check(KeyBindings.action(forKeyCode: 3) == .zoomUp && KeyBindings.action(forKeyCode: 8) == .zoomDown, "f / c scroll up / down")

// Key bindings: only left-hand keys 1-4, q-r, a-f, z-c (ANSI key codes)
let allowed: Set<UInt16> = [18, 19, 20, 21,   // 1-4
                            12, 13, 14, 15,   // q w e r
                            0, 1, 2, 3,       // a s d f
                            6, 7, 8]          // z x c
check(Set(KeyBindings.table.keys).isSubset(of: allowed), "bindings use only allowed keys")
check(Set(KeyBindings.table.values).count == KeyBindings.table.count, "no action bound twice")
check(Set(KeyBindings.table.values) == Set(Action.allCases), "every action has a key")

// Snapshot file names
let utc = TimeZone(identifier: "UTC")!
check(snapshotFilename(for: Date(timeIntervalSince1970: 0), timeZone: utc) == "lens-1970-01-01-000000-000.png",
      "snapshot filename format")
check(snapshotFilename(for: Date(timeIntervalSince1970: 0.5), timeZone: utc) != snapshotFilename(for: Date(timeIntervalSince1970: 0), timeZone: utc),
      "snapshot names differ within a second")

// Geometry
let unit = Quad(Point2(0, 0), Point2(1, 0), Point2(1, 1), Point2(0, 1))
check(abs(unit.area - 1) < 1e-9, "unit quad area")
check(unit.contains(Point2(0.5, 0.5)) && !unit.contains(Point2(1.5, 0.5)), "quad contains")
let shuffled = orderedQuad([Point2(1, 1), Point2(0, 0), Point2(0, 1), Point2(1, 0)])
check(shuffled == unit, "orderedQuad puts corners TL TR BR BL")
let hull = convexHull([Point2(0, 0), Point2(1, 0), Point2(1, 1), Point2(0, 1), Point2(0.5, 0.5), Point2(0.2, 0.9)])
check(hull.count == 4 && abs(polygonArea(hull) - 1) < 1e-9, "convex hull drops interior points")
let mq = maxAreaQuad(inConvex: convexHull([Point2(0, 0), Point2(1, 0), Point2(1, 1), Point2(0, 1), Point2(0.5, -0.02), Point2(1.02, 0.5)]))!
check(abs(mq.area - 1) < 0.05, "max-area quad finds the corners")
let rightHalf = clip(hull, lineFrom: Point2(0.5, 0), to: Point2(0.5, 1), keepPositive: false)
check(abs(polygonArea(rightHalf) - 0.5) < 1e-9, "clip halves the square")

// Layout
let fit = fitRect(contentAspect: 2, viewWidth: 100, viewHeight: 100)
check(fit.width == 100 && fit.height == 50 && fit.y == 25, "fitRect letterbox")
let vp = viewPoint(forReaderPoint: Point2(0, 0), region: .full(aspect: 1), viewWidth: 100, viewHeight: 100, rotated180: true)
check(vp.x == 0 && vp.y == 100, "reader top-left maps to view top-left when rotated")
let vp2 = viewPoint(forReaderPoint: Point2(0, 0), region: .full(aspect: 1), viewWidth: 100, viewHeight: 100, rotated180: false)
check(vp2.x == 100 && vp2.y == 0, "reader top-left maps to view bottom-right when not rotated")

// Framing
func model(left: Quad?, right: Quad?) -> PageModel {
    let spread = Quad(Point2(0.2, 0.1), Point2(0.8, 0.1), Point2(0.8, 0.9), Point2(0.2, 0.9))
    return PageModel(spread: spread, hull: spread.corners,
                     gutter: left == nil ? nil : Gutter(top: Point2(0.5, 0.1), bottom: Point2(0.5, 0.9), strength: 0.1),
                     left: left, right: right, focusLeft: nil, focusRight: nil, confidence: 1, aspect: 16.0 / 9)
}
let lq = Quad(Point2(0.2, 0.1), Point2(0.5, 0.1), Point2(0.5, 0.9), Point2(0.2, 0.9))
let rq = Quad(Point2(0.5, 0.1), Point2(0.8, 0.1), Point2(0.8, 0.9), Point2(0.5, 0.9))
let two = model(left: lq, right: rq)
check(Framing.region(for: nil, target: .left) == .full(aspect: 16.0 / 9), "no page shows the whole frame")
let fl = Framing.region(for: two, target: .left).normalisedBounds, fr = Framing.region(for: two, target: .right).normalisedBounds
check(fl.maxX < 0.55 && fl.minX < 0.2 && fr.minX > 0.45 && fr.maxX > 0.8, "left and right frame their own pages")
let fb = Framing.region(for: two, target: .both)
check(fb.normalisedBounds.minX < 0.2 && fb.normalisedBounds.maxX > 0.8, "both frames the whole spread")
check(Framing.region(for: two, target: .auto) == fb, "auto (unresolved) frames both")
let single = model(left: nil, right: nil)
check(Framing.region(for: single, target: .left) == Framing.region(for: single, target: .right), "single page: left = right")
let tiny = Quad(Point2(0.5, 0.5), Point2(0.52, 0.5), Point2(0.52, 0.52), Point2(0.5, 0.52))
let tinyRegion = Framing.region(for: model(left: tiny, right: tiny), target: .left)
check(tinyRegion.w >= 0.25 - 1e-9 && tinyRegion.h >= 0.25 - 1e-9, "never zooms in absurdly far")
let edge = Quad(Point2(-0.2, -0.1), Point2(0.5, -0.1), Point2(0.5, 1.2), Point2(-0.2, 1.2))
let eb = Framing.region(for: model(left: edge, right: rq), target: .left).normalisedBounds
check(eb.minX >= -1e-9 && eb.minY >= -1e-9 && eb.maxY <= 1 + 1e-9, "unturned cut-off page is clamped to the frame")
let fullR = ViewRegion.full(aspect: 2)
check(fullR.turned180().cx == 1 && fullR.turned180().cy == 0.5, "turned180 of the full frame is the full frame")
let offR = ViewRegion(cx: 0.5, cy: 0.3, w: 0.4, h: 0.4, angle: 0.2, aspect: 2)
check(offR.turned180().turned180().difference(to: offR).geometry < 1e-12, "turned180 twice is the identity")
check(abs(offR.relative(Point2(0.5, 0.3)).x - 0.5) < 1e-12 && abs(offR.relative(Point2(0.5, 0.3)).y - 0.5) < 1e-12, "region centre is (0.5, 0.5)")
check(abs(offR.relative(offR.corners[0]).x) < 1e-12 && abs(offR.relative(offR.corners[0]).y) < 1e-12, "region corner is (0, 0)")
check(abs(offR.relative(offR.corners[2]).x - 1) < 1e-12 && abs(offR.relative(offR.corners[2]).y - 1) < 1e-12, "opposite corner is (1, 1)")

// Rectify: a page turned 10 degrees is framed by a view turned the same way
var turnedModel = model(left: lq, right: rq)
turnedModel.angleLeft = AngleEstimate(degrees: 10, confidence: 0.9)
turnedModel.angleRight = AngleEstimate(degrees: -4, confidence: 0.9)
turnedModel.angleSpread = AngleEstimate(degrees: 2, confidence: 0.9)
check(Framing.region(for: turnedModel, target: .left, rectify: false).angle == 0, "rectify off: no turn")
check(abs(Framing.region(for: turnedModel, target: .left, rectify: true).angle - 10 * .pi / 180) < 1e-12, "rectify on: left page's angle")
check(abs(Framing.region(for: turnedModel, target: .right, rectify: true).angle + 4 * .pi / 180) < 1e-12, "rectify on: right page's angle")
check(abs(Framing.region(for: turnedModel, target: .both, rectify: true).angle - 2 * .pi / 180) < 1e-12, "rectify on: spread angle for both")
turnedModel.angleLeft = AngleEstimate(degrees: 10, confidence: 0.1)
check(Framing.region(for: turnedModel, target: .left, rectify: true).angle == 0, "rectify ignores an untrusted estimate")
turnedModel.angleLeft = AngleEstimate(degrees: 80, confidence: 0.9)
check(abs(Framing.region(for: turnedModel, target: .left, rectify: true).angle - 50 * .pi / 180) < 1e-12, "rectify is limited to 50 degrees (130-230 in all)")
// A rotated page is enclosed by the rotated view (all four page corners fall inside it)
let tilted = turned(15)
var tiltedModel = PageModel(spread: tilted, hull: tilted.corners, gutter: nil, left: nil, right: nil, focusLeft: nil, focusRight: nil, confidence: 1, aspect: 16.0 / 9)
tiltedModel.angleSpread = AngleEstimate(degrees: 15, confidence: 1)
let tiltedRegion = Framing.region(for: tiltedModel, target: .both, rectify: true)
var allInside = true
for c in tilted.corners {
    let r = tiltedRegion.relative(Point2(c.x * 16.0 / 9, c.y))
    if r.x < -1e-9 || r.x > 1 + 1e-9 || r.y < -1e-9 || r.y > 1 + 1e-9 { allInside = false }
}
check(allInside, "rotated view encloses the rotated page")
let unturnedRegion = Framing.region(for: tiltedModel, target: .both, rectify: false)
check(tiltedRegion.w * tiltedRegion.h < unturnedRegion.w * unturnedRegion.h * 0.85, "turning the view fits a tilted page more tightly")

// Focus score: sharp text beats blurred text, and brightness does not matter
func textPatch(blurRadius: Int, brightness: Float) -> [Float] {
    var l = [Float](repeating: 230 * brightness, count: 200 * 100)
    for y in stride(from: 8, to: 92, by: 7) { for x in 10..<190 where (x / 3) % 2 == 0 { l[y * 200 + x] = 40 * brightness; l[(y + 1) * 200 + x] = 40 * brightness } }
    return blurRadius > 0 ? PageDetector.boxBlur(l, width: 200, height: 100, radius: blurRadius) : l
}
let whole = Quad(Point2(0.05, 0.05), Point2(0.95, 0.05), Point2(0.95, 0.95), Point2(0.05, 0.95))
let sharpScore = PageDetector.focusScore(luma: textPatch(blurRadius: 0, brightness: 1), width: 200, height: 100, quad: whole)
let blurScore = PageDetector.focusScore(luma: textPatch(blurRadius: 2, brightness: 1), width: 200, height: 100, quad: whole)
let dimScore = PageDetector.focusScore(luma: textPatch(blurRadius: 0, brightness: 0.5), width: 200, height: 100, quad: whole)
check(sharpScore > blurScore * 1.5, "sharp text scores clearly above blurred text")
check(abs(sharpScore - dimScore) < 0.05 * sharpScore, "focus score ignores overall brightness")

// Text angle: synthetic lines of ink at known angles
func textLines(degrees: Double, lines: Int = 24, pitch: Double = 9) -> [Point2] {
    let a = degrees * .pi / 180
    var pts: [Point2] = []
    var seed: UInt32 = 12345
    func rand() -> Double { seed = seed &* 1664525 &+ 1013904223; return Double(seed >> 8) / Double(1 << 24) }
    for l in 0..<lines {
        let across = Double(l) * pitch - Double(lines) * pitch / 2
        var along = -120.0 + rand() * 10          // ragged left edge
        while along < 120 {
            let word = 12 + rand() * 40            // words and spaces of varied length
            var t = along
            while t < along + word {
                let p = Point2(320 + t * cos(a) - across * sin(a), 180 + t * sin(a) + across * cos(a))
                pts.append(p); pts.append(Point2(p.x - sin(a) * 1.3, p.y + cos(a) * 1.3))   // stroke thickness
                t += 0.7
            }
            along += word + 3 + rand() * 5
        }
    }
    return pts
}
for truth in [0.0, 3.0, -7.5, 12.0, -25.0, 40.0] {
    let est = PageAngle.textAngle(ink: textLines(degrees: truth))
    check(est != nil && abs(est!.degrees - truth) < 0.8, "text angle \(truth): got \(est?.degrees ?? .nan)")
    check((est?.confidence ?? 0) > 0.5, "text angle \(truth) is confident")
}
check(PageAngle.textAngle(ink: Array(textLines(degrees: 0).prefix(100))) == nil, "too little ink gives no estimate")
// Dots scattered with no line structure: low confidence
var rng: UInt32 = 99
var noise: [Point2] = []
for _ in 0..<3000 { rng = rng &* 1664525 &+ 1013904223; let x = Double(rng >> 16 & 0x3ff) / 1024 * 300 + 170; rng = rng &* 1664525 &+ 1013904223; noise.append(Point2(x, Double(rng >> 16 & 0x3ff) / 1024 * 200 + 80)) }
check((PageAngle.textAngle(ink: noise)?.confidence ?? 0) < 0.35, "structureless ink is not trusted")

// Edge angle: a page outline turned by 10 degrees (clockwise, y down) in a 16:9 frame
func turned(_ deg: Double) -> Quad {
    let a = deg * .pi / 180, aspect = 16.0 / 9
    func rot(_ x: Double, _ y: Double) -> Point2 { Point2((0.5 + (x * cos(a) - y * sin(a))) / aspect, 0.5 + x * sin(a) + y * cos(a)) }
    return Quad(rot(-0.3, -0.4), rot(0.3, -0.4), rot(0.3, 0.4), rot(-0.3, 0.4))
}
for truth in [0.0, 10.0, -20.0] {
    let e = PageAngle.edgeAngle(turned(truth), aspect: 16.0 / 9)
    check(abs(e.degrees - truth) < 0.5 && e.confidence > 0.9, "edge angle \(truth): got \(e.degrees)")
}
let ink10 = textLines(degrees: 10)
check(abs(PageAngle.best(ink: ink10, quad: turned(8), aspect: 16.0 / 9).degrees - 10) < 0.8, "text angle wins when the outline roughly agrees")
check(abs(PageAngle.best(ink: ink10, quad: turned(40), aspect: 16.0 / 9).degrees - 40) < 0.5, "outline wins when the text estimate contradicts it")
check(abs(PageAngle.best(ink: Array(ink10.prefix(50)), quad: turned(-6), aspect: 16.0 / 9).degrees + 6) < 0.5, "outline is used when there is too little text")
check(abs(turned(0).scaled(0.5).area - turned(0).area * 0.25) < 1e-9, "quad scaling")

// Hole filling and analysis maps
var ring = BinaryMask(width: 9, height: 9)
for y in 2...6 { for x in 2...6 { ring[x, y] = 1 } }
ring[4, 4] = 0
check(ring.filledHoles()[4, 4] == 1, "interior hole is filled")
var openC = ring; openC[2, 4] = 0; openC[3, 4] = 0
check(openC.filledHoles()[4, 4] == 0, "a hole open to the outside is not filled")

// A page lit unevenly (bright on the left, dim on the right) with text and a photo-like patch
func litPage() -> RGBAImage {
    var img = RGBAImage(width: 320, height: 180, fill: (214, 186, 148))
    for y in 20..<160 { for x in 40..<280 {
        let g = 1.0 - 0.45 * Double(x - 40) / 240.0            // paper brightness 1.0 ... 0.55
        let c = UInt8(235 * g)
        img.fillRect(x0: x, y0: y, x1: x + 1, y1: y + 1, color: (c, UInt8(Double(c) * 0.98), UInt8(Double(c) * 0.94)))
    } }
    var y = 28
    while y < 80 { img.fillRect(x0: 52, y0: y, x1: 268, y1: y + 2, color: (45, 44, 42)); y += 7 }
    // photo-like patch: smooth mid-tone gradient with noise
    var seed: UInt32 = 7
    for y in 96..<150 { for x in 120..<220 {
        seed = seed &* 1664525 &+ 1013904223
        let v = UInt8(30 + Int((seed >> 24) % 80))
        img.fillRect(x0: x, y0: y, x1: x + 1, y1: y + 1, color: (v, v, v))
    } }
    return img
}
let lit = litPage()
let litMask = PageDetector.paperMask(lit).largestComponent().mask.filledHoles()
let maps = PageMapBuilder.build(image: lit, pageMask: litMask)
func texel(_ m: AnalysisMaps, _ nx: Double, _ ny: Double, _ c: Int) -> Int {
    let x = Int(nx * Double(AnalysisMaps.width - 1)), y = Int(ny * Double(AnalysisMaps.height - 1))
    return Int(m.rgba[(y * AnalysisMaps.width + x) * 4 + c])
}
check(texel(maps, 0.5, 0.5, 0) > 200, "page mask is on over the page")
check(texel(maps, 0.05, 0.5, 0) < 30 && texel(maps, 0.95, 0.5, 0) < 30, "page mask is off over the desk")
let leftPaper = texel(maps, 0.2, 0.15, 1), rightPaper = texel(maps, 0.8, 0.15, 1)
check(leftPaper > rightPaper + 40, "paper level follows the uneven light (\(leftPaper) vs \(rightPaper))")
check(texel(maps, 0.5, 0.75, 2) > 150, "photo-like patch is flagged")
check(texel(maps, 0.3, 0.15, 2) < 30, "text is not flagged as a photo")
// Smooth shadowed paper is mid-tone against its surroundings but is not a photo
var shadowed = lit
shadowed.fillRect(x0: 120, y0: 96, x1: 220, y1: 150, color: (100, 98, 94))
let shadowMaps = PageMapBuilder.build(image: shadowed, pageMask: litMask)
check(texel(shadowMaps, 0.5, 0.75, 2) < 30, "smooth shadow is not flagged as a photo")

// Auto page selection
func focusModel(_ l: Double, _ r: Double) -> PageModel {
    var m = model(left: lq, right: rq); m.focusLeft = l; m.focusRight = r; return m
}
let auto = AutoPageSelector()
check(auto.resolve(nil, at: 0) == .both, "no model: both")
check(auto.resolve(focusModel(0.5, 0.2), at: 0) == .left, "first look takes the sharper page")
check(auto.resolve(focusModel(0.5, 0.55), at: 1) == .left, "a marginal difference does not switch")
check(auto.resolve(focusModel(0.3, 0.6), at: 2) == .left, "a clear difference does not switch at once")
check(auto.resolve(focusModel(0.3, 0.6), at: 2.5) == .left, "...nor after half a second")
check(auto.resolve(focusModel(0.3, 0.6), at: 2.8) == .right, "...but does after the hold time")
check(auto.resolve(focusModel(0.3, 0.6), at: 3.0) == .right, "and stays")
_ = auto.resolve(focusModel(0.6, 0.3), at: 4.0)
check(auto.resolve(focusModel(0.3, 0.6), at: 4.3) == .right, "a flicker back resets the timer")
check(auto.resolve(single, at: 5) == .both, "single page: both")
let blank = AutoPageSelector(); _ = blank.resolve(focusModel(0.4, 0.1), at: 0)
check(blank.resolve(focusModel(0.01, 0.03), at: 10) == .left, "blank pages keep the previous choice")

// Page zoom: stepping through a tall page at full width
var z = PageZoom()
check(z.stop(count: 4) == nil, "starts on the whole page")
check(z.up(count: 1) == nil && z.stop == nil, "a page that fits has nothing to scroll")
check(z.up(count: 4) == "Zoom: top" && z.stop == 0, "up from the whole page goes to the top")
check(z.up(count: 4) == "Zoom: top" && z.stop == 0, "up at the top stays at the top")
check(z.down(count: 4) == "Zoom: middle 2/4" && z.stop == 1, "down steps through the middle")
check(z.down(count: 4) == "Zoom: middle 3/4" && z.down(count: 4) == "Zoom: bottom" && z.stop == 3, "down reaches the bottom")
check(z.down(count: 4) == "Zoom: bottom" && z.stop == 3, "down at the bottom stays")
check(z.up(count: 4) == "Zoom: middle 3/4", "up steps back")
z.reset()
check(z.stop == nil, "reset returns to the whole page")
check(z.down(count: 4) == "Zoom: bottom", "down from the whole page goes to the bottom")
check(z.stop(count: 2) == 1, "a stop is kept inside a smaller range")
check(PageZoom.parse("top") == 0 && PageZoom.parse("bottom") == Int.max && PageZoom.parse("2") == 2 && PageZoom.parse("x") == nil, "parse")

// Page zoom geometry: a tall portrait page in a 16:9 window
let tallQuad = Quad(Point2(0.35, 0.02), Point2(0.65, 0.02), Point2(0.65, 0.98), Point2(0.35, 0.98))
var tallModel = PageModel(spread: tallQuad, hull: tallQuad.corners, gutter: nil, left: nil, right: nil, focusLeft: nil, focusRight: nil, confidence: 1, aspect: 16.0 / 9)
let tallFit = Framing.region(for: tallModel, target: .both)
let stops = Framing.zoomStopCount(for: tallModel, target: .both)
check(stops >= 3, "a tall page needs several stops (got \(stops))")
check(Framing.zoomStopCount(for: nil, target: .both) == 1, "no page: nothing to scroll")
let wideQuad = Quad(Point2(0.1, 0.3), Point2(0.9, 0.3), Point2(0.9, 0.7), Point2(0.1, 0.7))
let wideModel = PageModel(spread: wideQuad, hull: wideQuad.corners, gutter: nil, left: nil, right: nil, focusLeft: nil, focusRight: nil, confidence: 1, aspect: 16.0 / 9)
check(Framing.zoomStopCount(for: wideModel, target: .both) == 1, "a page that already fits has one stop")
check(Framing.region(for: wideModel, target: .both, zoomStop: 0) == Framing.region(for: wideModel, target: .both), "...and zooming it changes nothing")
let top = Framing.region(for: tallModel, target: .both, zoomStop: 0)
let bottom = Framing.region(for: tallModel, target: .both, zoomStop: stops - 1)
let middle = Framing.region(for: tallModel, target: .both, zoomStop: 1)
check(abs(top.w - tallFit.w) < 1e-9 && abs(bottom.w - tallFit.w) < 1e-9, "zoomed views keep the page's full width")
check(abs(top.h - tallFit.w / (16.0 / 9)) < 1e-9, "zoomed view has the window's aspect")
check(abs((top.cy - top.h / 2) - (tallFit.cy - tallFit.h / 2)) < 1e-9, "top stop is aligned with the top of the page")
check(abs((bottom.cy + bottom.h / 2) - (tallFit.cy + tallFit.h / 2)) < 1e-9, "bottom stop is aligned with the bottom of the page")
check(middle.cy > top.cy && middle.cy < bottom.cy, "middle stops lie between")
var overlapOK = true
for k in 0..<(stops - 1) {
    let a = Framing.region(for: tallModel, target: .both, zoomStop: k), b = Framing.region(for: tallModel, target: .both, zoomStop: k + 1)
    if (a.cy + a.h / 2) - (b.cy - b.h / 2) < 0.1 * a.h { overlapOK = false }   // consecutive views must overlap
}
check(overlapOK, "consecutive stops overlap, so no line is skipped")
// A turned page scrolls along its own axis and stays inside the page's fit region
tallModel.angleSpread = AngleEstimate(degrees: 12, confidence: 1)
let turnedFit = Framing.region(for: tallModel, target: .both, rectify: true)
let turnedTop = Framing.region(for: tallModel, target: .both, rectify: true, zoomStop: 0)
let turnedBottom = Framing.region(for: tallModel, target: .both, rectify: true, zoomStop: Framing.zoomStopCount(for: tallModel, target: .both, rectify: true) - 1)
check(abs(turnedTop.angle - turnedFit.angle) < 1e-12, "zoomed view keeps the page's turn")
var inside = true
for r in [turnedTop, turnedBottom] { for c in r.corners {
    let rel = turnedFit.relative(c)
    if rel.x < -1e-9 || rel.x > 1 + 1e-9 || rel.y < -1e-9 || rel.y > 1 + 1e-9 { inside = false }
} }
check(inside, "zoomed views of a turned page stay within the page")
check(abs(turnedFit.relative(turnedTop.corners[0]).y) < 1e-9 && abs(turnedFit.relative(turnedBottom.corners[2]).y - 1) < 1e-9, "top and bottom stops touch the page's own top and bottom edges")

// Dewarp: Coons mesh from a page outline
func rectOutline(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Point2] {
    [Point2(x0, y0), Point2(x1, y0), Point2(x1, y1), Point2(x0, y1)]
}
// A page bulging at top and bottom (a curved outline), 200 x 280 px, in an image 180 px high
func bulged(topBulge: Double, bottomBulge: Double) -> [Point2] {
    var pts: [Point2] = []
    for i in 0...20 { let u = Double(i) / 20; pts.append(Point2(60 + 200 * u, 20 - topBulge * 4 * u * (1 - u))) }          // top, bulging up
    for j in 1...20 { let v = Double(j) / 20; pts.append(Point2(260, 20 + 140 * v)) }                                      // right edge
    for i in stride(from: 19, through: 0, by: -1) { let u = Double(i) / 20; pts.append(Point2(60 + 200 * u, 160 + bottomBulge * 4 * u * (1 - u))) }   // bottom, bulging down
    for j in stride(from: 19, to: 0, by: -1) { let v = Double(j) / 20; pts.append(Point2(60, 20 + 140 * v)) }
    return pts
}
if let flat = DewarpBuilder.mesh(outline: rectOutline(60, 20, 260, 160), degrees: 0, unit: 180) {
    let tlp = flat.position(u: 0, v: 0), brp = flat.position(u: 1, v: 1), mid = flat.position(u: 0.5, v: 0.5)
    check(abs(tlp.x - 60.0 / 180) < 1e-9 && abs(tlp.y - 20.0 / 180) < 1e-9, "mesh top-left is the page's top-left corner")
    check(abs(brp.x - 260.0 / 180) < 1e-9 && abs(brp.y - 160.0 / 180) < 1e-9, "mesh bottom-right is the page's bottom-right corner")
    check(abs(mid.x - 160.0 / 180) < 1e-9 && abs(mid.y - 90.0 / 180) < 1e-9, "mesh centre is the page's centre")
    check(abs(flat.flatWidth - 200.0 / 180) < 1e-9 && abs(flat.flatHeight - 140.0 / 180) < 1e-9, "flat size of a rectangle is its own size")
} else { check(false, "mesh for a rectangle") }
if let curved = DewarpBuilder.mesh(outline: bulged(topBulge: 20, bottomBulge: 20), degrees: 0, unit: 180) {
    let topMid = curved.position(u: 0.5, v: 0), bottomMid = curved.position(u: 0.5, v: 1)
    check(abs(topMid.y - (20 - 20.0) / 180) < 0.01, "the mesh's top edge follows the curved outline (\(topMid.y * 180))")
    check(abs(bottomMid.y - (160 + 20.0) / 180) < 0.01, "the mesh's bottom edge follows the curved outline")
    // Interior rows between two bulging edges bulge in proportion: the middle row stays straight-ish.
    let midRow = curved.position(u: 0.5, v: 0.5).y, midEdge = curved.position(u: 0, v: 0.5).y
    check(abs(midRow - midEdge) < 0.03, "the middle of the page is carried between the two edges (\((midRow - midEdge) * 180))")
    check(curved.position(u: 0.5, v: 0.25).y < curved.position(u: 0.5, v: 0.5).y, "rows stay in order down the page")
} else { check(false, "mesh for a curved page") }
// A page turned 30 degrees: its own top-left is still its own top-left
func turnedRect(_ deg: Double) -> [Point2] {
    let a = deg * .pi / 180
    func rot(_ x: Double, _ y: Double) -> Point2 { Point2(160 + x * cos(a) - y * sin(a), 90 + x * sin(a) + y * cos(a)) }
    return [rot(-90, -60), rot(90, -60), rot(90, 60), rot(-90, 60)]
}
if let t = DewarpBuilder.mesh(outline: turnedRect(30), degrees: 30, unit: 180) {
    let want = turnedRect(30)[0]
    check(abs(t.position(u: 0, v: 0).x * 180 - want.x) < 1e-6 && abs(t.position(u: 0, v: 0).y * 180 - want.y) < 1e-6, "turned page: top-left corner is its own top-left")
    check(abs(t.flatWidth * 180 - 180) < 1e-6 && abs(t.flatHeight * 180 - 120) < 1e-6, "turned page: flat size is the page's real size")
} else { check(false, "mesh for a turned page") }
if let a = DewarpBuilder.mesh(outline: rectOutline(0, 0, 100, 150), degrees: 0, unit: 100),
   let b = DewarpBuilder.mesh(outline: rectOutline(0, 0, 120, 160), degrees: 0, unit: 100) {
    let (ea, eb) = DewarpBuilder.equalised(a, b)
    check(abs(ea.flatWidth - 1.1) < 1e-9 && ea.flatWidth == eb.flatWidth && ea.flatHeight == eb.flatHeight, "pages share one flat size")
    check(abs(a.blended(toward: b, 0.5).flatWidth - 1.1) < 1e-9, "meshes blend")
}
check(DewarpBuilder.mesh(outline: [Point2(0, 0), Point2(1, 1)], degrees: 0, unit: 100) == nil, "degenerate outline gives no mesh")
let ch = Chain([Point2(0, 0), Point2(3, 0), Point2(3, 4)])
check(abs(ch.length - 7) < 1e-9 && ch.point(at: 3.0 / 7) == Point2(3, 0) && abs(ch.point(at: 0.5).y - 0.5) < 1e-9, "chain arclength parameterisation")

// Text-flow dewarp: lines following a known fanning direction field
func fanTheta(_ p: Point2) -> Double { (-0.12 + 0.0009 * (p.x - 100) + 0.0002 * (p.y - 150)) }   // radians, about -7 deg at left, +2 at right
func fanInk() -> [Point2] {
    var pts: [Point2] = []
    var seed: UInt32 = 5
    func rand() -> Double { seed = seed &* 1664525 &+ 1013904223; return Double(seed >> 8) / Double(1 << 24) }
    // Trace lines of ink along the field, one every 9 px down the left margin.
    var y = 40.0
    while y < 260 {
        var p = Point2(60, y)
        var onWord = true, left = 20 + rand() * 40
        for _ in 0..<420 {
            let t = fanTheta(p)
            if onWord { pts.append(p); pts.append(Point2(p.x - sin(t) * 1.3, p.y + cos(t) * 1.3)) }
            left -= 0.7
            if left <= 0 { onWord.toggle(); left = onWord ? 15 + rand() * 40 : 3 + rand() * 5 }
            p = Point2(p.x + cos(t) * 0.7, p.y + sin(t) * 0.7)
            if p.x > 330 { break }
        }
        y += 9
    }
    return pts
}
let fanPolygon = [Point2(50, 30), Point2(340, 30), Point2(340, 270), Point2(50, 270)]
let fanPts = fanInk()
if let field = OrientationField.fit(ink: fanPts, polygon: fanPolygon) {
    var worst = 0.0
    for p in [Point2(100, 60), Point2(200, 150), Point2(300, 240), Point2(120, 230), Point2(290, 70)] {
        worst = max(worst, abs(field.theta(at: p) - fanTheta(p)) * 180 / .pi)
    }
    check(worst < 2.0, "orientation field recovers a fanning line direction to within 2 degrees (worst \(worst))")
    if let mesh = DewarpBuilder.mesh(field: field, polygon: fanPolygon, unit: 300) {
        // Every row of the mesh must run along the true text direction at that point.
        var worstRow = 0.0
        for j in stride(from: 2, to: mesh.ny, by: 5) { for i in stride(from: 2, to: mesh.nx - 2, by: 4) {
            let a = mesh.point(i - 1, j), b = mesh.point(i + 1, j)
            let measured = atan2(b.y - a.y, b.x - a.x)
            let mid = Point2((a.x + b.x) / 2 * 300, (a.y + b.y) / 2 * 300)
            worstRow = max(worstRow, abs(measured - fanTheta(mid)) * 180 / .pi)
        } }
        check(worstRow < 3.0, "mesh rows follow the text lines (worst \(worstRow) degrees off)")
        check(mesh.flatWidth * 300 > 200 && mesh.flatHeight * 300 > 150, "flat page has a sensible size (\(mesh.flatWidth * 300) x \(mesh.flatHeight * 300))")
        // The page's left and right edges become straight columns of the mesh: its outer columns sit at the outline
        var edgeSpread = 0.0
        for j in stride(from: 6, to: mesh.ny - 5, by: 4) {
            edgeSpread = max(edgeSpread, abs(mesh.point(0, j).x * 300 - 52.35), abs(mesh.point(mesh.nx, j).x * 300 - 337.65))
        }
        check(edgeSpread < 6, "mesh spans edge to edge (worst \(edgeSpread) px off the outline)")
        // Rows must stay in order down the page (no folds)
        var ordered = true
        for i in stride(from: 0, through: mesh.nx, by: 4) { for j in 0..<mesh.ny where mesh.point(i, j + 1).y <= mesh.point(i, j).y - 1e-9 && false { ordered = false } }
        let rowYs = (0...mesh.ny).map { mesh.point(mesh.nx / 2, $0).y }
        for k in 1..<rowYs.count where rowYs[k] <= rowYs[k - 1] { ordered = false }
        check(ordered, "mesh rows do not fold over")
    } else { check(false, "mesh from the orientation field") }
} else { check(false, "orientation field from the fanning text") }
check(OrientationField.fit(ink: Array(fanPts.prefix(200)), polygon: fanPolygon) == nil, "no field without enough ink")
if let line = DewarpBuilder.robustLine([100, 102, 104, 106, 108, 110, 112, 114, 116, 118, 120, 40, 124, 126, 128, 130, 132, 134, 136, 138]) {
    check(abs(line.b - 2) < 0.15 && abs(line.a - 100) < 2, "robust line ignores a wild value (a \(line.a), b \(line.b))")
} else { check(false, "robust line") }
check(DewarpBuilder.robustLine([1, 2]) == nil, "robust line needs enough values")
// Shear: a vertical page edge tilted 3 degrees, lines at -7 degrees (normal at -7 + 90): the edge is 10 degrees off the normal
let uniform = OrientationField(coefficients: [-7 * .pi / 180, 0, 0, 0, 0, 0], centre: Point2(0, 0), scale: 100)
let phi = 3.0 * .pi / 180
let edgeTop = Point2(100, 100), edgeBottom = Point2(100 - 200 * sin(phi), 100 + 200 * cos(phi))
check(abs(uniform.shear(edgeTop: edgeTop, edgeBottom: edgeBottom) * 180 / .pi - 10) < 1e-6, "shear between a vertical edge and the line normals")
let steep = Point2(100 + 200, 100 + 10)
check(abs(uniform.shear(edgeTop: edgeTop, edgeBottom: steep) * 180 / .pi) <= 25 + 1e-9, "shear is limited to 25 degrees")
let d0 = uniform.down(Point2(0, 0)), d1 = uniform.down(Point2(0, 0), shear: 0)
check(abs(d0.x - d1.x) < 1e-12 && abs(d0.y - d1.y) < 1e-12, "zero shear is the plain normal")
let sheared = uniform.down(Point2(0, 0), shear: 10 * .pi / 180)
check(abs(atan2(sheared.y, sheared.x) - (uniform.theta(at: Point2(0, 0)) + .pi / 2 + 10 * .pi / 180)) < 1e-9, "sheared down direction")

// Upside-down view of a flat page: same part of the page, turned half way round
let flatTop = ViewRegion(cx: 0.5, cy: 0.2, w: 1, h: 0.4, angle: 0, aspect: 16.0 / 9)
let flatTopUpsideDown = flatTop.upsideDown()
check(flatTopUpsideDown.cx == flatTop.cx && flatTopUpsideDown.cy == flatTop.cy, "upside down keeps the same part of the page")
check(abs(flatTopUpsideDown.angle - .pi) < 1e-12, "upside down is a half turn")
let upLeft = flatTopUpsideDown.relative(Point2(flatTop.cx - flatTop.w / 2, flatTop.cy - flatTop.h / 2))
check(abs(upLeft.x - 1) < 1e-9 && abs(upLeft.y - 1) < 1e-9, "the page's top-left corner lands at the view's bottom-right when upside down")

// Reading hint: where the eye left off after a scroll
let hintTall = Framing.region(for: tallModel, target: .both, zoomStop: nil)
let st0 = Framing.region(for: tallModel, target: .both, zoomStop: 0)
let st1 = Framing.region(for: tallModel, target: .both, zoomStop: 1)
if let down = ReadingHint.forScroll(from: st0, to: st1) {
    check(down.dimLess, "scrolling down washes out the content above the old bottom edge")
    let oldBottom = Point2(st1.cx, st0.cy + st0.h / 2)
    check(abs(down.amount(at: oldBottom)) < 1e-9, "no wash at the old bottom edge")
    check(down.amount(at: Point2(st1.cx, st1.cy - st1.h / 2 + 0.001)) > 0.99, "full wash at the top of the new view")
    check(down.amount(at: Point2(st1.cx, st1.cy + st1.h / 2 - 0.001)) < 1e-9, "unseen content at the bottom is untouched")
    let mid = down.amount(at: Point2(st1.cx, st0.cy + st0.h / 2 - down.band / 2))
    check(mid > 0.3 && mid < 0.7, "the wash fades smoothly towards the old bottom edge (\(mid))")
} else { check(false, "hint for scrolling down") }
if let up = ReadingHint.forScroll(from: st1, to: st0) {
    check(!up.dimLess, "scrolling up washes out the content below the old top edge")
    check(up.amount(at: Point2(st0.cx, st0.cy + st0.h / 2 - 0.001)) > 0.99, "full wash at the bottom of the new view")
    check(up.amount(at: Point2(st0.cx, st0.cy - st0.h / 2 + 0.001)) < 1e-9, "unseen content at the top is untouched")
} else { check(false, "hint for scrolling up") }
check(ReadingHint.forScroll(from: st0, to: st0) == nil, "no hint without a scroll")
let farStop = Framing.zoomStopCount(for: tallModel, target: .both) - 1
check(ReadingHint.forScroll(from: st0, to: Framing.region(for: tallModel, target: .both, zoomStop: farStop)) == nil, "no hint when the views do not overlap")
// The same boundary holds in the display frame when the picture is turned 180 degrees
if let h = ReadingHint.forScroll(from: st0, to: st1) {
    let p = Point2(1.0, st1.cy - 0.05)
    let q = Point2(16.0 / 9 - p.x, 1 - p.y)
    check(abs(h.amount(at: p) - h.turned180(aspect: 16.0 / 9).amount(at: q)) < 1e-9, "hint is the same in a turned display")
}
// Turned pages: the boundary follows the page's own axis
if let h = ReadingHint.forScroll(from: turnedTop, to: Framing.region(for: tallModel, target: .both, rectify: true, zoomStop: 1)) {
    let n = Framing.region(for: tallModel, target: .both, rectify: true, zoomStop: 1)
    check(abs(h.axis.x * h.axis.x + h.axis.y * h.axis.y - 1) < 1e-9 && abs(h.axis.x + sin(n.angle)) < 1e-9, "axis is the page's down direction")
    check(h.amount(at: n.corners[0]) > 0.99, "top-left of the turned view is fully washed")
} else { check(false, "hint on a turned page") }
check(ReadingHint.strength(elapsed: 0) == 1 && ReadingHint.strength(elapsed: 1.0) == 1, "hint holds at full strength")
check(abs(ReadingHint.strength(elapsed: 1.2 + 0.65) - 0.5) < 1e-9, "then fades linearly")
check(ReadingHint.strength(elapsed: 3) == 0 && ReadingHint.isFinished(elapsed: 3), "and is gone after ~2.5 s")

// Region animation
let anim = RegionAnimator()
let dest = ViewRegion(cx: 0.6, cy: 0.4, w: 0.8, h: 0.8, angle: 0.1, aspect: 16.0 / 9)
anim.setTarget(dest)
func gap(_ a: ViewRegion, _ b: ViewRegion) -> Double { let d = a.difference(to: b); return d.geometry + d.angle }
var prev = gap(anim.current, dest), monotone = true
for _ in 0..<120 { anim.step(1.0 / 60); let d = gap(anim.current, dest); if d > prev + 1e-12 { monotone = false }; prev = d }
check(monotone && prev < 0.002, "region approaches its target smoothly and settles within ~2 s")
let anim2 = RegionAnimator()
for _ in 0..<5 { anim2.step(1.0 / 60) }
var nudged = ViewRegion.full(aspect: 16.0 / 9); nudged.cx += 0.005
anim2.setTarget(nudged)
check(anim2.target == .full(aspect: 16.0 / 9), "tiny target changes are ignored (deadband)")
var wobble = ViewRegion.full(aspect: 16.0 / 9); wobble.angle = 0.004
anim2.setTarget(wobble)
check(anim2.target.angle == 0, "a quarter-degree wobble is ignored")
wobble.angle = 0.03
anim2.setTarget(wobble)
check(anim2.target.angle == 0.03, "a larger turn is followed")
let anim3 = RegionAnimator(); anim3.setTarget(dest); anim3.step(0.2)
check(gap(anim3.current, dest) < gap(.full(aspect: 16.0 / 9), dest) * 0.1, "about 200 ms covers most of the move")

// Overlay mapping with a zoomed and turned region
let reg = ViewRegion(cx: 0.9, cy: 0.5, w: 0.5 * 2, h: 1, angle: 0, aspect: 2)
let mid = viewPoint(forReaderPoint: Point2(0.45, 0.5), region: reg, viewWidth: 100, viewHeight: 100, rotated180: true)
check(abs(mid.x - 50) < 1e-9 && abs(mid.y - 50) < 1e-9, "region centre maps to view centre")
let edgeP = viewPoint(forReaderPoint: Point2(0.2, 0), region: reg, viewWidth: 100, viewHeight: 100, rotated180: true)
check(abs(edgeP.x - 0) < 1e-9 && abs(edgeP.y - 100) < 1e-9, "region corner maps to view corner")
let flippedMid = viewPoint(forReaderPoint: Point2(0.45, 0.5), region: reg.turned180(), viewWidth: 100, viewHeight: 100, rotated180: false)
check(abs(flippedMid.x - 50) < 1e-9 && abs(flippedMid.y - 50) < 1e-9, "without the neutral turn the same point maps to the same place")
let spun = ViewRegion(cx: 1, cy: 0.5, w: 1, h: 1, angle: .pi / 2, aspect: 2)
let spunP = viewPoint(forReaderPoint: Point2(0.5 + 0.25, 0.5), region: spun, viewWidth: 100, viewHeight: 100, rotated180: true)
// Text running downward (a quarter turn clockwise) is brought upright by turning the picture
// anticlockwise, which carries a point to the right of centre up to the top.
check(abs(spunP.x - 50) < 1e-9 && abs(spunP.y - 100) < 1e-9, "a quarter-turned region maps points around its centre (\(spunP))")

// Page detection on a synthetic scene: tan desk, cream page with dark text lines
func scene(page: (Int, Int, Int, Int)) -> RGBAImage {
    var img = RGBAImage(width: 320, height: 180, fill: (214, 186, 148))
    img.fillRect(x0: page.0, y0: page.1, x1: page.2, y1: page.3, color: (236, 232, 222))
    var y = page.1 + 8
    while y < page.3 - 8 { img.fillRect(x0: page.0 + 10, y0: y, x1: page.2 - 10, y1: y + 2, color: (40, 40, 40)); y += 7 }
    return img
}
let found = PageDetector.detectSpread(scene(page: (60, 20, 260, 160)))
check(found != nil, "finds the synthetic page")
if let f = found {
    check(abs(f.spread.corners[0].x - 60.0 / 320) < 0.03 && abs(f.spread.corners[2].x - 260.0 / 320) < 0.03, "synthetic page x extent")
    check(abs(f.spread.corners[0].y - 20.0 / 180) < 0.03 && abs(f.spread.corners[2].y - 160.0 / 180) < 0.03, "synthetic page y extent")
    check(f.confidence > 0.8, "solid page has high confidence")
}
check(PageDetector.detectSpread(RGBAImage(width: 320, height: 180, fill: (214, 186, 148))) == nil, "bare desk has no page")

// Gutter and page split: two cream pages with a darker crease down the middle
func spreadScene(gutterX: Int, tilt: Double = 0) -> RGBAImage {
    var img = RGBAImage(width: 320, height: 180, fill: (214, 186, 148))
    img.fillRect(x0: 40, y0: 20, x1: 280, y1: 160, color: (236, 232, 222))
    for y in 20..<160 {
        let cx = gutterX + Int(tilt * Double(y - 90))
        img.fillRect(x0: cx - 4, y0: y, x1: cx + 5, y1: y + 1, color: (172, 171, 168))
        img.fillRect(x0: cx - 1, y0: y, x1: cx + 2, y1: y + 1, color: (132, 131, 128))
    }
    var y = 28
    while y < 150 {
        img.fillRect(x0: 52, y0: y, x1: gutterX - 22, y1: y + 2, color: (40, 40, 40))
        img.fillRect(x0: gutterX + 22, y0: y, x1: 268, y1: y + 2, color: (40, 40, 40))
        y += 7
    }
    return img
}
if let sp = PageDetector.detectSpread(spreadScene(gutterX: 150)) {
    check(sp.gutter != nil, "finds the crease")
    if let g = sp.gutter {
        check(abs(g.top.x * 320 - 150) < 4 && abs(g.bottom.x * 320 - 150) < 4, "crease position")
    }
    check(sp.left != nil && sp.right != nil, "splits into two pages")
    if let l = sp.left, let r = sp.right {
        check(l.centre.x < 150.0 / 320 && r.centre.x > 150.0 / 320, "left page is on the left")
        check(abs(l.area - r.area) < 0.2 * sp.spread.area, "split pages cover the spread between them")
    }
} else { check(false, "finds the synthetic spread") }
if let tilted = PageDetector.detectSpread(spreadScene(gutterX: 160, tilt: 0.12)), let g = tilted.gutter {
    check(g.bottom.x > g.top.x, "tilted crease leans the right way")
} else { check(false, "finds a tilted crease") }
check(PageDetector.detectSpread(scene(page: (60, 20, 260, 160)))?.gutter == nil, "plain page has no crease")

// Tracker
func result(_ shift: Double, conf: Double = 1) -> SpreadResult {
    let q = Quad(Point2(0.2 + shift, 0.1), Point2(0.8 + shift, 0.1), Point2(0.8 + shift, 0.9), Point2(0.2 + shift, 0.9))
    return SpreadResult(hull: q.corners, spread: q, areaFraction: 0.5, gutter: nil, left: nil, right: nil, maps: nil, meshLeft: nil, meshRight: nil, meshSpread: nil, angleSpread: nil, angleLeft: nil, angleRight: nil, focusLeft: nil, focusRight: nil, confidence: conf, aspect: 16.0 / 9)
}
let tracker = PageTracker()
check(tracker.update(nil, at: 0) == nil, "no model before any detection")
check(tracker.update(result(0), at: 0.1) != nil, "first detection creates the model")
tracker.update(result(0.02), at: 0.2)
check(abs(tracker.model!.spread.corners[0].x - 0.208) < 1e-9, "small change is blended (40%)")
tracker.update(result(0.5), at: 0.3)
check(abs(tracker.model!.spread.corners[0].x - 0.208) < 1e-9, "isolated jump is ignored")
tracker.update(result(0.0), at: 0.4)
check(tracker.model!.spread.corners[0].x < 0.25, "model carries on after the outlier")
for t in 0..<3 { tracker.update(result(0.5), at: 0.5 + Double(t) * 0.1) }
check(abs(tracker.model!.spread.corners[0].x - 0.7) < 1e-9, "persistent new layout re-locks")
tracker.update(result(0.5, conf: 0.1), at: 1.0)
check(tracker.model != nil, "low-confidence frame holds the last model")
check(tracker.update(nil, at: 5.0) == nil, "model drops after a long dropout")

// A spread appearing or vanishing counts as a layout change, not noise
func spreadResult(split: Bool) -> SpreadResult {
    var r = result(0)
    if split {
        r.gutter = Gutter(top: Point2(0.5, 0.1), bottom: Point2(0.5, 0.9), strength: 0.1)
        r.left = Quad(Point2(0.2, 0.1), Point2(0.5, 0.1), Point2(0.5, 0.9), Point2(0.2, 0.9))
        r.right = Quad(Point2(0.5, 0.1), Point2(0.8, 0.1), Point2(0.8, 0.9), Point2(0.5, 0.9))
    }
    return r
}
let t2 = PageTracker()
for i in 0..<3 { t2.update(spreadResult(split: true), at: Double(i) * 0.1) }
check(t2.model?.gutter != nil && t2.model?.left != nil, "tracker carries gutter and pages")
t2.update(spreadResult(split: false), at: 0.4)
check(t2.model?.gutter != nil, "one frame without a crease does not drop it")
for i in 0..<3 { t2.update(spreadResult(split: false), at: 0.5 + Double(i) * 0.1) }
check(t2.model?.gutter == nil, "persistent loss of the crease changes the layout")

if failures == 0 { print("all checks passed") } else { exit(1) }
