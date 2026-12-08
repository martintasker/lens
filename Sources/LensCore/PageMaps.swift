import Foundation

/// Small per-frame maps the renderer needs for binarising, in the reader's orientation.
/// One RGBA texel per cell (`width` x `height`, top row first):
///  - R: page mask, 255 on paper (holes such as photos filled), 0 elsewhere (soft at edges)
///  - G: paper level, the brightness of blank paper there (0...255), for flattening uneven light
///  - B: image-ness, 255 where the content looks like a photograph rather than print
struct AnalysisMaps {
    static let width = 160
    static let height = 90
    var rgba: [UInt8]
    /// Bumped whenever the content changes, so the renderer knows to re-upload.
    var version = 0

    /// Linear blend toward `other` (0...1 weight on `other`).
    func blended(toward other: AnalysisMaps, _ t: Double) -> AnalysisMaps {
        guard rgba.count == other.rgba.count else { return other }
        var out = other
        for i in 0..<rgba.count {
            out.rgba[i] = UInt8(max(0, min(255, Double(rgba[i]) + (Double(other.rgba[i]) - Double(rgba[i])) * t)))
        }
        return out
    }
}

enum PageMapBuilder {
    /// Paper level estimated per block: the brightness of blank paper is a high percentile
    /// of each block, which ink does not drag down.
    static let paperPercentile = 0.85
    /// A block is photo-like when this fraction of its pixels are mid-tones after flattening.
    static let imageMidtoneFraction = 0.55
    /// ...and has texture: local standard deviation at least this fraction of the paper level.
    /// (Blank shadowed paper is mid-tone too, but smooth; photographs are not.)
    static let imageMinTexture: Float = 0.09
    /// A pixel counts as ink when darker than this fraction of the local paper level. (Thin print is
    /// blurred at analysis resolution, so its strokes are only moderately dark.)
    static let inkFraction: Float = 0.85

    /// - Parameters:
    ///   - image: the frame at analysis resolution (reader's orientation)
    ///   - pageMask: paper region, any resolution (typically half of `image`)
    static func build(image: RGBAImage, pageMask: BinaryMask) -> AnalysisMaps {
        build(image: image, pageMask: pageMask, inkMask: nil).maps
    }

    /// As `build`, and also returns ink points (analysis pixels) for text-angle estimation:
    /// pixels clearly darker than the local paper level and lying on paper (`inkMask`, if given).
    static func build(image: RGBAImage, pageMask: BinaryMask, inkMask: BinaryMask?) -> (maps: AnalysisMaps, ink: [Point2]) {
        let w = image.width, h = image.height
        let luma = image.luma()

        // Paper level on a grid of roughly 8-pixel cells: fine enough to follow the shading
        // towards the gutter, coarse enough that each cell still contains blank paper.
        let gw = max(2, w / 8), gh = max(2, h / 8)
        var level = [Float](repeating: 200, count: gw * gh)
        for gy in 0..<gh { for gx in 0..<gw {
            var hist = [Int](repeating: 0, count: 64)
            var n = 0
            for y in (gy * h / gh)..<((gy + 1) * h / gh) { for x in (gx * w / gw)..<((gx + 1) * w / gw) {
                hist[min(63, Int(luma[y * w + x] / 4))] += 1; n += 1
            } }
            let target = Int(Double(n) * paperPercentile)
            var acc = 0, bin = 0
            while bin < 63 { acc += hist[bin]; if acc >= target { break }; bin += 1 }
            level[gy * gw + gx] = Float(bin * 4 + 2)
        } }
        // Smooth lightly. (No max filter: at a steep shadow edge it would borrow the bright
        // side's paper level and turn the shadow into ink.)
        level = gridBlur(level, gw, gh)

        // Photo-like blocks (about 16 pixels): mostly mid-tones against the *surrounding* paper.
        // The per-block level cannot be used here: inside a large photograph it is just the
        // photograph's own bright tones. So take the brightest paper level within a wide window,
        // counting only cells that are on the page (not loose papers or desk beyond it).
        var onPage = level
        for gy in 0..<gh { for gx in 0..<gw {
            let mx = min(pageMask.width - 1, (gx * 2 + 1) * pageMask.width / (gw * 2))
            let my = min(pageMask.height - 1, (gy * 2 + 1) * pageMask.height / (gh * 2))
            if pageMask[mx, my] == 0 { onPage[gy * gw + gx] = 0 }
        } }
        let surrounding = gridMax(onPage, gw, gh, radius: 8)
        let pw = max(2, w / 16), ph = max(2, h / 16)
        var photo = BinaryMask(width: pw, height: ph)
        for gy in 0..<ph { for gx in 0..<pw {
            let cx = min(gw - 1, (gx * 2 + 1) * gw / (pw * 2)), cy = min(gh - 1, (gy * 2 + 1) * gh / (ph * 2))
            let paper = max(surrounding[cy * gw + cx] > 0 ? surrounding[cy * gw + cx] : level[cy * gw + cx], 40)
            var mid = 0, n = 0
            var sum: Float = 0, sumSquares: Float = 0
            for y in (gy * h / ph)..<((gy + 1) * h / ph) { for x in (gx * w / pw)..<((gx + 1) * w / pw) {
                let l = luma[y * w + x]
                let v = l / paper
                if v > 0.25 && v < 0.75 { mid += 1 }
                sum += l; sumSquares += l * l
                n += 1
            } }
            let mean = sum / Float(n)
            let texture = max(0, sumSquares / Float(n) - mean * mean).squareRoot() / paper
            photo[gx, gy] = Double(mid) / Double(n) >= imageMidtoneFraction && texture >= imageMinTexture ? 1 : 0
        } }
        // Only clusters of several blocks count; isolated text-like blocks do not.
        let clusters = photo.eroded(1).dilated(1)

        // Assemble the output texture.
        let ow = AnalysisMaps.width, oh = AnalysisMaps.height
        var out = [UInt8](repeating: 255, count: ow * oh * 4)
        for y in 0..<oh { for x in 0..<ow {
            let i = (y * ow + x) * 4
            out[i] = maskValue(pageMask, x, y, ow, oh)
            out[i + 1] = UInt8(max(0, min(255, bilinear(level, gw, gh, x, y, ow, oh))))
        } }
        let clusterGrid = clusters.cells.map { Float($0) * 255 }
        for y in 0..<oh { for x in 0..<ow {
            out[(y * ow + x) * 4 + 2] = UInt8(max(0, min(255, bilinear(clusterGrid, pw, ph, x, y, ow, oh))))
        } }
        // Ink points: dark against the local paper, and on paper (not on a hand or the desk).
        var ink: [Point2] = []
        if let onPaper = inkMask {
            let step = 1
            for y in stride(from: 0, to: h, by: step) { for x in stride(from: 0, to: w, by: step) {
                let mx = min(onPaper.width - 1, x * onPaper.width / w), my = min(onPaper.height - 1, y * onPaper.height / h)
                guard onPaper[mx, my] == 1 else { continue }
                let paper = bilinear(level, gw, gh, x * ow / w, y * oh / h, ow, oh)
                if paper > 60, luma[y * w + x] < inkFraction * paper { ink.append(Point2(Double(x), Double(y))) }
            } }
            if ink.count > 20000 { ink = stride(from: 0, to: ink.count, by: ink.count / 20000 + 1).map { ink[$0] } }
        }
        return (AnalysisMaps(rgba: out), ink)
    }

    /// Mean of the mask cells under one output texel (soft edges where it straddles the border).
    private static func maskValue(_ m: BinaryMask, _ x: Int, _ y: Int, _ ow: Int, _ oh: Int) -> UInt8 {
        let x0 = x * m.width / ow, x1 = max(x0 + 1, (x + 1) * m.width / ow)
        let y0 = y * m.height / oh, y1 = max(y0 + 1, (y + 1) * m.height / oh)
        var sum = 0, n = 0
        for yy in y0..<min(y1, m.height) { for xx in x0..<min(x1, m.width) { sum += Int(m[xx, yy]); n += 1 } }
        return n == 0 ? 0 : UInt8(sum * 255 / n)
    }

    /// Bilinear sample of a coarse grid at the centre of output texel (x, y).
    private static func bilinear(_ g: [Float], _ gw: Int, _ gh: Int, _ x: Int, _ y: Int, _ ow: Int, _ oh: Int) -> Float {
        let fx = (Float(x) + 0.5) / Float(ow) * Float(gw) - 0.5
        let fy = (Float(y) + 0.5) / Float(oh) * Float(gh) - 0.5
        let x0 = max(0, min(gw - 1, Int(floor(fx)))), y0 = max(0, min(gh - 1, Int(floor(fy))))
        let x1 = min(gw - 1, x0 + 1), y1 = min(gh - 1, y0 + 1)
        let tx = max(0, min(1, fx - Float(x0))), ty = max(0, min(1, fy - Float(y0)))
        let top = g[y0 * gw + x0] * (1 - tx) + g[y0 * gw + x1] * tx
        let bottom = g[y1 * gw + x0] * (1 - tx) + g[y1 * gw + x1] * tx
        return top * (1 - ty) + bottom * ty
    }

    private static func gridMax(_ g: [Float], _ gw: Int, _ gh: Int, radius r: Int) -> [Float] {
        var out = g
        for y in 0..<gh { for x in 0..<gw {
            var m = g[y * gw + x]
            for dy in -r...r { for dx in -r...r {
                let xx = x + dx, yy = y + dy
                if xx >= 0, xx < gw, yy >= 0, yy < gh { m = max(m, g[yy * gw + xx]) }
            } }
            out[y * gw + x] = m
        } }
        return out
    }

    private static func gridBlur(_ g: [Float], _ gw: Int, _ gh: Int) -> [Float] {
        var out = g
        for y in 0..<gh { for x in 0..<gw {
            var sum: Float = 0, n: Float = 0
            for dy in -1...1 { for dx in -1...1 {
                let xx = x + dx, yy = y + dy
                if xx >= 0, xx < gw, yy >= 0, yy < gh { sum += g[yy * gw + xx]; n += 1 }
            } }
            out[y * gw + x] = sum / n
        } }
        return out
    }
}
