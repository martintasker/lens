import Foundation

/// A point in normalised image coordinates: x to the right, y downwards, both
/// 0...1 across the frame. Values outside 0...1 are allowed (a page can extend
/// beyond the frame). All analysis is expressed in the *reader's* orientation,
/// i.e. after the camera image has been turned through 180 degrees.
struct Point2: Equatable {
    var x: Double
    var y: Double

    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    static func + (a: Point2, b: Point2) -> Point2 { Point2(a.x + b.x, a.y + b.y) }
    static func - (a: Point2, b: Point2) -> Point2 { Point2(a.x - b.x, a.y - b.y) }
    static func * (a: Point2, s: Double) -> Point2 { Point2(a.x * s, a.y * s) }

    var length: Double { (x * x + y * y).squareRoot() }
    func distance(to p: Point2) -> Double { (self - p).length }
    func lerp(to p: Point2, _ t: Double) -> Point2 { self + (p - self) * t }
}

/// A quadrilateral, corners in order top-left, top-right, bottom-right, bottom-left
/// (as seen by the reader, though a tilted page may not be strictly "top" first).
struct Quad: Equatable {
    var corners: [Point2]   // always 4

    init(_ tl: Point2, _ tr: Point2, _ br: Point2, _ bl: Point2) { corners = [tl, tr, br, bl] }

    var centre: Point2 {
        Point2(corners.map { $0.x }.reduce(0, +) / 4, corners.map { $0.y }.reduce(0, +) / 4)
    }

    /// Area by the shoelace formula (positive for either winding).
    var area: Double {
        var sum = 0.0
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    /// Mean distance between corresponding corners.
    func distance(to other: Quad) -> Double {
        (0..<4).map { corners[$0].distance(to: other.corners[$0]) }.reduce(0, +) / 4
    }

    func lerp(to other: Quad, _ t: Double) -> Quad {
        Quad(corners[0].lerp(to: other.corners[0], t), corners[1].lerp(to: other.corners[1], t),
             corners[2].lerp(to: other.corners[2], t), corners[3].lerp(to: other.corners[3], t))
    }

    /// The quad scaled about its centre (factor < 1 shrinks it).
    func scaled(_ f: Double) -> Quad {
        let c = centre
        func g(_ p: Point2) -> Point2 { c + (p - c) * f }
        return Quad(g(corners[0]), g(corners[1]), g(corners[2]), g(corners[3]))
    }

    /// Axis-aligned bounding box as (minX, minY, maxX, maxY).
    var bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        (corners.map { $0.x }.min()!, corners.map { $0.y }.min()!,
         corners.map { $0.x }.max()!, corners.map { $0.y }.max()!)
    }

    /// Whether a point lies inside (convex quad, either winding).
    func contains(_ p: Point2) -> Bool {
        var sign = 0.0
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            let cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
            if cross != 0 {
                if sign != 0 && (cross > 0) != (sign > 0) { return false }
                sign = cross
            }
        }
        return true
    }
}

// MARK: Hulls and quad fitting

/// Convex hull (Andrew's monotone chain), counter-clockwise in a y-up frame
/// (clockwise as drawn with y down). Duplicate points are tolerated.
func convexHull(_ input: [Point2]) -> [Point2] {
    let pts = input.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
    guard pts.count > 2 else { return pts }
    func cross(_ o: Point2, _ a: Point2, _ b: Point2) -> Double {
        (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
    }
    var lower: [Point2] = []
    for p in pts {
        while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
        lower.append(p)
    }
    var upper: [Point2] = []
    for p in pts.reversed() {
        while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
        upper.append(p)
    }
    lower.removeLast(); upper.removeLast()
    return lower + upper
}

/// Area of a simple polygon (shoelace), always positive.
func polygonArea(_ p: [Point2]) -> Double {
    guard p.count > 2 else { return 0 }
    var sum = 0.0
    for i in 0..<p.count {
        let a = p[i], b = p[(i + 1) % p.count]
        sum += a.x * b.y - b.x * a.y
    }
    return abs(sum) / 2
}

/// Orders four points as top-left, top-right, bottom-right, bottom-left (y down),
/// by angle around the centroid starting from the top-left-most corner.
func orderedQuad(_ pts: [Point2]) -> Quad {
    precondition(pts.count == 4)
    let c = Point2(pts.map { $0.x }.reduce(0, +) / 4, pts.map { $0.y }.reduce(0, +) / 4)
    // With y down, increasing atan2 goes clockwise on screen.
    let byAngle = pts.sorted { atan2($0.y - c.y, $0.x - c.x) < atan2($1.y - c.y, $1.x - c.x) }
    // Start at the point closest to the top-left (smallest x + y).
    let start = byAngle.indices.min { byAngle[$0].x + byAngle[$0].y < byAngle[$1].x + byAngle[$1].y }!
    let r = (0..<4).map { byAngle[(start + $0) % 4] }
    return Quad(r[0], r[1], r[2], r[3])
}

/// The largest-area quadrilateral whose corners are vertices of a convex polygon.
/// For a page outline this lands on the page corners. Vertices are subsampled to
/// at most `maxVertices` so the brute-force search stays cheap.
func maxAreaQuad(inConvex hull: [Point2], maxVertices: Int = 36) -> Quad? {
    guard hull.count >= 4 else { return nil }
    var v = hull
    if v.count > maxVertices {
        v = (0..<maxVertices).map { hull[$0 * hull.count / maxVertices] }
    }
    let n = v.count
    var best = -1.0
    var bestIdx = (0, 1, 2, 3)
    for i in 0..<n - 3 { for j in (i + 1)..<n - 2 { for k in (j + 1)..<n - 1 { for l in (k + 1)..<n {
        let a = polygonArea([v[i], v[j], v[k], v[l]])
        if a > best { best = a; bestIdx = (i, j, k, l) }
    } } } }
    return orderedQuad([v[bestIdx.0], v[bestIdx.1], v[bestIdx.2], v[bestIdx.3]])
}

/// Clips a convex polygon to the half-plane on one side of a directed line
/// (`keepLeft` keeps points with positive cross product), Sutherland-Hodgman.
func clip(_ poly: [Point2], lineFrom a: Point2, to b: Point2, keepPositive: Bool) -> [Point2] {
    func side(_ p: Point2) -> Double {
        let s = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
        return keepPositive ? s : -s
    }
    var out: [Point2] = []
    for i in 0..<poly.count {
        let p = poly[i], q = poly[(i + 1) % poly.count]
        let sp = side(p), sq = side(q)
        if sp >= 0 { out.append(p) }
        if (sp >= 0) != (sq >= 0) {
            let t = sp / (sp - sq)
            out.append(p.lerp(to: q, t))
        }
    }
    return out
}
