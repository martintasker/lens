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

/// What the detector found in one frame (all in the reader's orientation,
/// normalised coordinates, see `Point2`).
struct SpreadResult {
    /// Outline of the paper region (convex hull), normalised.
    var hull: [Point2]
    /// Four-corner fit to the whole visible paper region.
    var spread: Quad
    /// Fraction of the frame covered by the paper region.
    var areaFraction: Double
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
        return SpreadResult(hull: hull, spread: quad, areaFraction: Double(area) / total, confidence: confidence,
                            aspect: Double(image.width) / Double(image.height))
    }
}
