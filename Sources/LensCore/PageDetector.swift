import Foundation

/// Tunable thresholds for finding paper in a frame.
struct PageDetectorParams {
    /// Paper is cream/white: low colour saturation. The wooden desk and skin are
    /// markedly more saturated.
    var maxSaturation: Float = 0.07
    /// Pixels darker than this (0...255) are never paper (deep shadow, dark objects).
    var minBrightness: Float = 70
    /// Radius (in analysis pixels) of the closing that bridges printed text.
    var closeRadius = 3
    /// Radius of the opening that removes slivers (fingers, thin edges).
    var openRadius = 2
    /// Minimum fraction of the frame the page region must cover to count.
    var minAreaFraction = 0.06
    /// Gutter search: the spine must lie within this central fraction of the region's width.
    var gutterCentralBand = 0.5
    /// Gutter search: largest spine tilt, as horizontal run per unit of height.
    var gutterMaxSlope = 0.25
    /// A crease at least this much darker than the paper beside it (relative) counts.
    var gutterMinStrength: Float = 0.022
    /// Each page must be at least this fraction of the whole region.
    var minPageFraction = 0.15
}

enum PageDetector {
    /// Foreground = paper-like pixels.
    static func paperMask(_ image: RGBAImage, params p: PageDetectorParams = PageDetectorParams()) -> BinaryMask {
        var m = BinaryMask(width: image.width, height: image.height)
        for i in 0..<image.width * image.height {
            let r = Float(image.pixels[i * 4]), g = Float(image.pixels[i * 4 + 1]), b = Float(image.pixels[i * 4 + 2])
            let mx = max(r, g, b), mn = min(r, g, b)
            guard mx >= p.minBrightness else { continue }
            if (mx - mn) / mx <= p.maxSaturation { m.cells[i] = 1 }
        }
        return m.closed(p.closeRadius).opened(p.openRadius)
    }
}

/// The line where the two pages of a spread meet: from its upper end to its lower end,
/// normalised, in the reader's frame.
struct Gutter {
    var top: Point2
    var bottom: Point2
    /// Relative darkness of the crease against the paper beside it.
    var strength: Double

    func lerp(to o: Gutter, _ t: Double) -> Gutter {
        Gutter(top: top.lerp(to: o.top, t), bottom: bottom.lerp(to: o.bottom, t), strength: strength + (o.strength - strength) * t)
    }
    func distance(to o: Gutter) -> Double { (top.distance(to: o.top) + bottom.distance(to: o.bottom)) / 2 }
}

/// What the detector found in one frame (all in the reader's orientation,
/// normalised coordinates, see `Point2`).
struct SpreadResult {
    /// Outline of the paper region (convex hull), normalised.
    var hull: [Point2]
    /// Four-corner fit to the whole visible paper region.
    var spread: Quad
    /// Fraction of the frame covered by the paper region.
    var areaFraction: Double
    /// The spine between the two pages, if the region is a two-page spread.
    var gutter: Gutter?
    /// The reader's left and right pages (only when a gutter was found).
    var left: Quad?
    var right: Quad?
    /// Maps for binarising (page mask, paper level, photo-likeness).
    var maps: AnalysisMaps?
    /// Flattening meshes for each page and for the region as a single page.
    var meshLeft: DewarpMesh?
    var meshRight: DewarpMesh?
    var meshSpread: DewarpMesh?
    /// How far the whole region, and each page, is turned from upright.
    var angleSpread: AngleEstimate?
    var angleLeft: AngleEstimate?
    var angleRight: AngleEstimate?
    /// Sharpness of each page (see `focusScore`), when the spread was split.
    var focusLeft: Double?
    var focusRight: Double?
    /// 0...1: how page-like the region is (solid, reasonably sized).
    var confidence: Double
    /// Width / height of the analysed frame (normalised coordinates are anisotropic).
    var aspect: Double
}

extension PageDetector {
    /// Finds the main paper region (the page or the open spread) in a frame.
    static func detectSpread(_ image: RGBAImage, params p: PageDetectorParams = PageDetectorParams()) -> SpreadResult? {
        // Work at a modest size: a few hundred pixels across is plenty for geometry.
        let small = image.width > 400 ? image.downscaled(by: image.width / 320) : image
        let mask = paperMask(small, params: p)
        let (region, area) = mask.largestComponent()
        let total = Double(small.width * small.height)
        guard Double(area) / total >= p.minAreaFraction else { return nil }

        let hullPx = convexHull(region.extremePoints())
        guard hullPx.count >= 4, let quadPx = maxAreaQuad(inConvex: hullPx) else { return nil }

        let w = Double(small.width), h = Double(small.height)
        func norm(_ p: Point2) -> Point2 { Point2(p.x / w, p.y / h) }
        let hull = hullPx.map(norm)
        let quad = Quad(norm(quadPx.corners[0]), norm(quadPx.corners[1]), norm(quadPx.corners[2]), norm(quadPx.corners[3]))

        // Solidity: how much of the hull is actually paper. A finger bite or a bit of
        // desk is fine; a ragged, sparse region is not a page.
        let hullArea = polygonArea(hullPx)
        let solidity = hullArea > 0 ? Double(area) / hullArea : 0
        let confidence = max(0, min(1, (solidity - 0.6) / 0.35))

        var gutter: Gutter?, left: Quad?, right: Quad?
        var leftOutline: [Point2]?, rightOutline: [Point2]?
        if let g = findGutter(luma: small.luma(), width: small.width, height: small.height, hull: hullPx, params: p) {
            let leftPoly = clip(hullPx, lineFrom: g.top, to: g.bottom, keepPositive: true)
            let rightPoly = clip(hullPx, lineFrom: g.top, to: g.bottom, keepPositive: false)
            let whole = polygonArea(hullPx)
            if whole > 0, polygonArea(leftPoly) / whole >= p.minPageFraction, polygonArea(rightPoly) / whole >= p.minPageFraction,
               let lq = maxAreaQuad(inConvex: convexHull(leftPoly)), let rq = maxAreaQuad(inConvex: convexHull(rightPoly)) {
                leftOutline = leftPoly; rightOutline = rightPoly
                gutter = Gutter(top: norm(g.top), bottom: norm(g.bottom), strength: Double(g.strength))
                left = Quad(norm(lq.corners[0]), norm(lq.corners[1]), norm(lq.corners[2]), norm(lq.corners[3]))
                right = Quad(norm(rq.corners[0]), norm(rq.corners[1]), norm(rq.corners[2]), norm(rq.corners[3]))
            }
        }
        var focusLeft: Double?, focusRight: Double?
        if let l = left, let r = right {
            let lumaFull = image.luma()
            focusLeft = focusScore(luma: lumaFull, width: image.width, height: image.height, quad: l)
            focusRight = focusScore(luma: lumaFull, width: image.width, height: image.height, quad: r)
        }
        // Trim the mask a little: the shadowed underside of the page block is not paper to read.
        let (maps, ink) = PageMapBuilder.build(image: image, pageMask: region.filledHoles().eroded(1), inkMask: region)

        // Page rotation: text lines where there are enough of them, else the page outline.
        let iw = Double(image.width), ih = Double(image.height), aspect = iw / ih
        // Only the interior of each page counts: the crease and the shadowed page edges are long
        // dark bands that would swamp the text lines.
        func inside(_ q: Quad) -> [Point2] {
            let s = q.scaled(0.9)
            let pq = Quad(Point2(s.corners[0].x * iw, s.corners[0].y * ih), Point2(s.corners[1].x * iw, s.corners[1].y * ih),
                          Point2(s.corners[2].x * iw, s.corners[2].y * ih), Point2(s.corners[3].x * iw, s.corners[3].y * ih))
            return ink.filter { pq.contains($0) }
        }
        let spreadInk = (left != nil && right != nil) ? inside(left!) + inside(right!) : inside(quad)
        let angleSpread = PageAngle.best(ink: spreadInk, quad: quad, aspect: aspect)
        let angleLeft = left.map { PageAngle.best(ink: inside($0), quad: $0, aspect: aspect) }
        let angleRight = right.map { PageAngle.best(ink: inside($0), quad: $0, aspect: aspect) }
        // Flattening meshes, in frame-height units. Where a page has enough text, the mesh follows its
        // text lines; otherwise it follows the page outline (page rotation, when trusted, tells which
        // corner is top-left).
        func turn(_ e: AngleEstimate?) -> Double { (e?.confidence ?? 0) >= 0.3 ? max(-PageAngle.maxDegrees, min(PageAngle.maxDegrees, e!.degrees)) : 0 }
        let toImage = Double(image.width) / Double(small.width)
        // The gutter is a straight vertical edge of each page: it fixes how far the page's vertical
        // direction is sheared from the normal to its text lines.
        let gutterImage = gutter.map { (top: Point2($0.top.x * iw, $0.top.y * ih), bottom: Point2($0.bottom.x * iw, $0.bottom.y * ih)) }
        func mesh(forOutline outline: [Point2], degrees: Double) -> DewarpMesh? {
            let poly = outline.map { Point2($0.x * toImage, $0.y * toImage) }
            let hullImage = convexHull(poly)
            let pageInk = ink.filter { pointInConvex($0, hullImage) }
            let field = OrientationField.fit(ink: pageInk, polygon: poly)
            let shear = field.flatMap { f in gutterImage.map { f.shear(edgeTop: $0.top, edgeBottom: $0.bottom) } } ?? 0
            let flow = field.flatMap { DewarpBuilder.mesh(field: $0, polygon: poly, unit: ih, shear: shear) }
            if let m = flow { return m }
            return DewarpBuilder.mesh(outline: poly, degrees: degrees, unit: ih)
        }
        var meshLeft = leftOutline.flatMap { mesh(forOutline: $0, degrees: turn(angleLeft)) }
        var meshRight = rightOutline.flatMap { mesh(forOutline: $0, degrees: turn(angleRight)) }
        if let l = meshLeft, let r = meshRight { (meshLeft, meshRight) = DewarpBuilder.equalised(l, r) }
        let meshSpread = gutter == nil ? mesh(forOutline: hullPx, degrees: turn(angleSpread)) : nil
        return SpreadResult(hull: hull, spread: quad, areaFraction: Double(area) / total, gutter: gutter, left: left, right: right,
                            maps: maps, meshLeft: meshLeft, meshRight: meshRight, meshSpread: meshSpread, angleSpread: angleSpread, angleLeft: angleLeft, angleRight: angleRight,
                            focusLeft: focusLeft, focusRight: focusRight,
                            confidence: confidence, aspect: Double(image.width) / Double(image.height))
    }
}

extension PageDetector {
    /// Finds the spine of an open book inside the paper region: the line (allowing some tilt)
    /// along which the image is darkest relative to the paper `d` pixels either side. Coordinates
    /// are analysis pixels. Returns nil when no crease stands out.
    static func findGutter(luma: [Float], width: Int, height: Int, hull: [Point2],
                           params p: PageDetectorParams) -> (top: Point2, bottom: Point2, strength: Float)? {
        let xs = hull.map { $0.x }, ys = hull.map { $0.y }
        guard let hx0 = xs.min(), let hx1 = xs.max(), let hy0 = ys.min(), let hy1 = ys.max() else { return nil }
        let regionW = hx1 - hx0, regionH = hy1 - hy0
        guard regionW > 20, regionH > 20 else { return nil }

        // Smooth away text texture; the crease is a broad, low-frequency dark band.
        let L = boxBlur(luma, width: width, height: height, radius: 2)
        let meanLuma = max(1, hullMean(L, width: width, height: height, hull: hull))

        let d = max(4, Int((regionW * 0.04).rounded()))
        let yStart = Int(max(0, hy0) + regionH * 0.08), yEnd = Int(min(Double(height - 1), hy1) - regionH * 0.08)
        guard yEnd > yStart else { return nil }
        let yMid = Double(yStart + yEnd) / 2

        let band = p.gutterCentralBand
        let xLo = Int(hx0 + regionW * (0.5 - band / 2)), xHi = Int(hx0 + regionW * (0.5 + band / 2))
        var best: (score: Float, xc: Int, slope: Double) = (-Float.infinity, 0, 0)
        let slopeSteps = 21
        for xc in stride(from: xLo, through: xHi, by: 1) {
            for si in 0..<slopeSteps {
                let slope = -p.gutterMaxSlope + 2 * p.gutterMaxSlope * Double(si) / Double(slopeSteps - 1)
                var sum: Float = 0, n: Float = 0
                for y in stride(from: yStart, through: yEnd, by: 2) {
                    let x = Int((Double(xc) + slope * (Double(y) - yMid)).rounded())
                    guard x - d >= 0, x + d < width else { continue }
                    let centre = L[y * width + x]
                    sum += 0.5 * (L[y * width + x - d] + L[y * width + x + d]) - centre
                    n += 1
                }
                guard n > Float(yEnd - yStart) / 4 else { continue }
                let score = sum / n / meanLuma
                if score > best.score { best = (score, xc, slope) }
            }
        }
        guard best.score >= p.gutterMinStrength else { return nil }
        let top = Point2(Double(best.xc) + best.slope * (hy0 - yMid), hy0)
        let bottom = Point2(Double(best.xc) + best.slope * (hy1 - yMid), hy1)
        return (top, bottom, best.score)
    }

    static func boxBlur(_ src: [Float], width: Int, height: Int, radius r: Int) -> [Float] {
        var tmp = src, out = src
        for y in 0..<height { for x in 0..<width {
            var sum: Float = 0, n: Float = 0
            for dx in -r...r { let xx = x + dx; if xx >= 0 && xx < width { sum += src[y * width + xx]; n += 1 } }
            tmp[y * width + x] = sum / n
        } }
        for y in 0..<height { for x in 0..<width {
            var sum: Float = 0, n: Float = 0
            for dy in -r...r { let yy = y + dy; if yy >= 0 && yy < height { sum += tmp[yy * width + x]; n += 1 } }
            out[y * width + x] = sum / n
        } }
        return out
    }

    /// Mean of `values` over the pixels inside a convex polygon (sampled on a coarse grid).
    static func hullMean(_ values: [Float], width: Int, height: Int, hull: [Point2]) -> Float {
        var sum: Float = 0, n: Float = 0
        let q = hull.count >= 4 ? hull : []
        guard !q.isEmpty else { return 128 }
        for y in stride(from: 0, to: height, by: 3) { for x in stride(from: 0, to: width, by: 3) {
            if pointInConvex(Point2(Double(x), Double(y)), q) { sum += values[y * width + x]; n += 1 }
        } }
        return n > 0 ? sum / n : 128
    }

    static func pointInConvex(_ p: Point2, _ poly: [Point2]) -> Bool {
        var sign = 0.0
        for i in 0..<poly.count {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            let c = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
            if c != 0 { if sign != 0 && (c > 0) != (sign > 0) { return false }; sign = c }
        }
        return true
    }
}

extension PageDetector {
    /// How sharp the image is inside a (normalised) quad: the mean of the strongest 10% of
    /// Laplacian responses, divided by the mean brightness so a shadowed page is not
    /// penalised for being dim. Printed text gives plenty of edges; a defocused page loses
    /// the peaks. A blank page scores low whatever its focus (nothing to measure).
    static func focusScore(luma: [Float], width: Int, height: Int, quad: Quad) -> Double {
        let px = quad.corners.map { Point2($0.x * Double(width), $0.y * Double(height)) }
        let b = Quad(px[0], px[1], px[2], px[3]).bounds
        let x0 = max(1, Int(b.minX)), x1 = min(width - 2, Int(b.maxX))
        let y0 = max(1, Int(b.minY)), y1 = min(height - 2, Int(b.maxY))
        guard x1 > x0, y1 > y0 else { return 0 }
        let inside = Quad(px[0], px[1], px[2], px[3])

        var histogram = [Int](repeating: 0, count: 256)   // |Laplacian| in steps of 2
        var count = 0
        var brightness: Double = 0
        for y in y0...y1 { for x in x0...x1 {
            guard inside.contains(Point2(Double(x), Double(y))) else { continue }
            let i = y * width + x
            let lap = abs(4 * luma[i] - luma[i - 1] - luma[i + 1] - luma[i - width] - luma[i + width])
            histogram[min(255, Int(lap / 2))] += 1
            brightness += Double(luma[i]); count += 1
        } }
        guard count > 50, brightness > 0 else { return 0 }
        let keep = max(1, count / 10)
        var taken = 0, sum = 0.0
        for bin in stride(from: 255, through: 0, by: -1) where taken < keep {
            let n = min(histogram[bin], keep - taken)
            sum += Double(n) * (Double(bin) * 2 + 1)
            taken += n
        }
        return (sum / Double(taken)) / (brightness / Double(count))
    }
}

/// Chooses which page `auto` shows: the sharper one, but only switching when the other
/// page has been clearly sharper for a while, so it does not flip on small focus changes.
final class AutoPageSelector {
    /// The other page must score this many times higher than the current one...
    var margin = 1.3
    /// ...continuously for this many seconds.
    var holdTime = 0.7
    /// Both scores must exceed this for the comparison to mean anything (blank pages).
    var minimumScore = 0.05

    private(set) var choice: PageTarget = .both
    private var challengerSince: Double?

    /// The page to show now (`left`, `right` or `both`).
    func resolve(_ model: PageModel?, at time: Double) -> PageTarget {
        guard let m = model else { return choice }
        guard m.gutter != nil, let l = m.focusLeft, let r = m.focusRight else {
            // One page in view: nothing to choose between.
            challengerSince = nil
            return .both
        }
        guard max(l, r) >= minimumScore else { return choice == .both ? .both : choice }
        let sharper: PageTarget = l >= r ? .left : .right
        let (best, current) = sharper == .left ? (l, r) : (r, l)

        switch choice {
        case .left, .right:
            if sharper == choice { challengerSince = nil; return choice }
            // The other page is sharper; is it so by enough, for long enough?
            if best > current * margin {
                let since = challengerSince ?? time
                challengerSince = since
                if time - since >= holdTime { choice = sharper; challengerSince = nil }
            } else {
                challengerSince = nil
            }
        default:
            choice = sharper; challengerSince = nil   // first look: take the sharper page
        }
        return choice
    }
}
