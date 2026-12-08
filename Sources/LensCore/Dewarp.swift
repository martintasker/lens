import Foundation

/// A grid that maps a flat page (u, v in 0...1, v downward) to positions in the camera frame
/// (reader's orientation, frame-height units): the page as it lies curled and tilted on the desk.
/// Showing the page through this grid, rather than as photographed, flattens it.
struct DewarpMesh {
    var nx: Int            // cells across
    var ny: Int            // cells down
    var points: [Point2]   // (nx + 1) * (ny + 1), row-major, top row first
    /// Size of the flattened page in frame-height units: how big it would be laid flat.
    var flatWidth: Double
    var flatHeight: Double
    var version = 0

    func point(_ i: Int, _ j: Int) -> Point2 { points[j * (nx + 1) + i] }

    /// Bilinear position of the flat-page point (u, v).
    func position(u: Double, v: Double) -> Point2 {
        let gx = max(0, min(Double(nx) - 1e-9, u * Double(nx))), gy = max(0, min(Double(ny) - 1e-9, v * Double(ny)))
        let i = Int(gx), j = Int(gy)
        let fx = gx - Double(i), fy = gy - Double(j)
        let top = point(i, j).lerp(to: point(i + 1, j), fx)
        let bottom = point(i, j + 1).lerp(to: point(i + 1, j + 1), fx)
        return top.lerp(to: bottom, fy)
    }

    /// Linear blend toward another mesh of the same shape (nil-safe: a different shape replaces).
    func blended(toward o: DewarpMesh, _ t: Double) -> DewarpMesh {
        guard nx == o.nx, ny == o.ny else { return o }
        var r = o
        for k in 0..<points.count { r.points[k] = points[k].lerp(to: o.points[k], t) }
        r.flatWidth = flatWidth + (o.flatWidth - flatWidth) * t
        r.flatHeight = flatHeight + (o.flatHeight - flatHeight) * t
        return r
    }

    func withFlatSize(width: Double, height: Double) -> DewarpMesh {
        var r = self; r.flatWidth = width; r.flatHeight = height; return r
    }
}

/// A polyline parameterised by arclength.
struct Chain {
    let points: [Point2]
    private let cumulative: [Double]
    let length: Double

    init(_ pts: [Point2]) {
        points = pts
        var c = [0.0]
        for i in 1..<pts.count { c.append(c[i - 1] + pts[i].distance(to: pts[i - 1])) }
        cumulative = c
        length = c.last ?? 0
    }

    /// The point a fraction `t` (0...1) of the way along by arclength.
    func point(at t: Double) -> Point2 {
        guard points.count > 1, length > 0 else { return points.first ?? Point2(0, 0) }
        let target = max(0, min(1, t)) * length
        // Binary search for the segment containing `target`.
        var lo = 0, hi = cumulative.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if cumulative[mid] <= target { lo = mid } else { hi = mid } }
        let span = cumulative[hi] - cumulative[lo]
        return points[lo].lerp(to: points[hi], span > 0 ? (target - cumulative[lo]) / span : 0)
    }

    var reversed: Chain { Chain(points.reversed()) }
}

enum DewarpBuilder {
    static let defaultColumns = 24
    static let defaultRows = 32

    /// Builds the flattening mesh for one page from its outline.
    ///
    /// - Parameters:
    ///   - outline: the page's outline (any vertex order, convex or not; its convex hull is used),
    ///     in analysis pixels.
    ///   - degrees: the page's rotation from upright (clockwise), used to tell which corner is top-left.
    ///   - unit: pixels per frame-height unit (the analysis image height), to express the mesh in
    ///     frame-height units.
    /// The four sides of the outline become the top, bottom, left and right curves, and a Coons patch
    /// blends them into the interior, so a curved edge pulls the page's text lines with it.
    static func mesh(outline: [Point2], degrees: Double, unit: Double,
                     columns nx: Int = defaultColumns, rows ny: Int = defaultRows) -> DewarpMesh? {
        var hull = convexHull(outline)
        guard hull.count >= 4, let quad = maxAreaQuad(inConvex: hull) else { return nil }

        // Visual order TL -> TR -> BR -> BL is positive area in y-down coordinates.
        var signed = 0.0
        for i in 0..<hull.count { let a = hull[i], b = hull[(i + 1) % hull.count]; signed += a.x * b.y - b.x * a.y }
        if signed < 0 { hull.reverse() }

        // Name the corners in the page's own (turned) frame.
        let c = quad.centre
        let a = degrees * .pi / 180
        func rotated(_ p: Point2) -> Point2 {
            let ox = p.x - c.x, oy = p.y - c.y
            return Point2(ox * cos(a) + oy * sin(a), -ox * sin(a) + oy * cos(a))
        }
        let corners = quad.corners
        let r = corners.map(rotated)
        func pick(_ key: (Point2) -> Double, max wantMax: Bool) -> Int {
            let keys = r.map(key)
            return keys.indices.max { wantMax ? keys[$0] < keys[$1] : keys[$0] > keys[$1] }!
        }
        let tl = pick({ $0.x + $0.y }, max: false), br = pick({ $0.x + $0.y }, max: true)
        let tr = pick({ $0.x - $0.y }, max: true), bl = pick({ $0.x - $0.y }, max: false)
        guard Set([tl, tr, br, bl]).count == 4 else { return nil }

        func hullIndex(_ p: Point2) -> Int { hull.indices.min { hull[$0].distance(to: p) < hull[$1].distance(to: p) }! }
        let iTL = hullIndex(corners[tl]), iTR = hullIndex(corners[tr]), iBR = hullIndex(corners[br]), iBL = hullIndex(corners[bl])
        let n = hull.count
        // Walking round the hull in visual order must meet TL, TR, BR, BL in that order.
        func steps(_ from: Int, _ to: Int) -> Int { (to - from + n) % n }
        guard steps(iTL, iTR) + steps(iTR, iBR) + steps(iBR, iBL) + steps(iBL, iTL) == n else { return nil }
        func chain(_ from: Int, _ to: Int) -> [Point2] { (0...steps(from, to)).map { hull[(from + $0) % n] } }

        let top = Chain(chain(iTL, iTR))
        let right = Chain(chain(iTR, iBR))
        let bottom = Chain(chain(iBR, iBL)).reversed      // BL -> BR
        let left = Chain(chain(iBL, iTL)).reversed        // TL -> BL
        guard top.length > 0, right.length > 0, bottom.length > 0, left.length > 0 else { return nil }

        let p00 = top.point(at: 0), p10 = top.point(at: 1), p01 = bottom.point(at: 0), p11 = bottom.point(at: 1)
        var pts: [Point2] = []
        pts.reserveCapacity((nx + 1) * (ny + 1))
        for j in 0...ny {
            let v = Double(j) / Double(ny)
            for i in 0...nx {
                let u = Double(i) / Double(nx)
                // Coons patch: blend the two pairs of opposite sides and remove the doubly counted corners.
                let t = top.point(at: u), b = bottom.point(at: u), l = left.point(at: v), rr = right.point(at: v)
                let x = (1 - v) * t.x + v * b.x + (1 - u) * l.x + u * rr.x
                    - ((1 - u) * (1 - v) * p00.x + u * (1 - v) * p10.x + (1 - u) * v * p01.x + u * v * p11.x)
                let y = (1 - v) * t.y + v * b.y + (1 - u) * l.y + u * rr.y
                    - ((1 - u) * (1 - v) * p00.y + u * (1 - v) * p10.y + (1 - u) * v * p01.y + u * v * p11.y)
                pts.append(Point2(x / unit, y / unit))
            }
        }
        let width = (top.length + bottom.length) / 2 / unit
        let height = (left.length + right.length) / 2 / unit
        return DewarpMesh(nx: nx, ny: ny, points: pts, flatWidth: width, flatHeight: height)
    }

    /// Two pages share one flat size (real pages are the same size; in the picture the nearer or
    /// less foreshortened one merely looks bigger). Returns both with the mean size.
    static func equalised(_ a: DewarpMesh, _ b: DewarpMesh) -> (DewarpMesh, DewarpMesh) {
        let w = (a.flatWidth + b.flatWidth) / 2, h = (a.flatHeight + b.flatHeight) / 2
        return (a.withFlatSize(width: w, height: h), b.withFlatSize(width: w, height: h))
    }
}
