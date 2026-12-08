import Foundation

/// Which part of the book to show.
enum PageTarget: String, CaseIterable {
    case left, both, right, auto

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// The part of the frame shown in the window: a rectangle that may be turned.
///
/// Lengths are in units of the frame's height, so rotations are not distorted: the frame
/// spans x in 0...aspect and y in 0...1. The rectangle has centre (cx, cy), size w x h along
/// its own axes, and its x-axis points in direction (cos angle, sin angle), the angle being
/// clockwise on screen (y down). Showing it upright therefore rotates the picture by -angle.
struct ViewRegion: Equatable {
    var cx: Double, cy: Double
    var w: Double, h: Double
    var angle: Double        // radians
    var aspect: Double       // frame width / height

    static func full(aspect: Double) -> ViewRegion {
        ViewRegion(cx: aspect / 2, cy: 0.5, w: aspect, h: 1, angle: 0, aspect: aspect)
    }

    var regionAspect: Double { w / h }

    /// The same region seen from the other side of a 180-degree turn of the frame.
    func turned180() -> ViewRegion {
        ViewRegion(cx: aspect - cx, cy: 1 - cy, w: w, h: h, angle: angle, aspect: aspect)
    }

    func lerp(to o: ViewRegion, _ t: Double) -> ViewRegion {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        return ViewRegion(cx: mix(cx, o.cx), cy: mix(cy, o.cy), w: mix(w, o.w), h: mix(h, o.h),
                          angle: mix(angle, o.angle), aspect: o.aspect)
    }

    /// Position and size difference in height units, and angle difference in radians.
    func difference(to o: ViewRegion) -> (geometry: Double, angle: Double) {
        (max(abs(cx - o.cx), abs(cy - o.cy), abs(w - o.w), abs(h - o.h)), abs(angle - o.angle))
    }

    /// The four corners in frame coordinates (height units): top-left, top-right, bottom-right, bottom-left.
    var corners: [Point2] {
        let c = cos(angle), s = sin(angle)
        func at(_ lx: Double, _ ly: Double) -> Point2 { Point2(cx + lx * c - ly * s, cy + lx * s + ly * c) }
        return [at(-w / 2, -h / 2), at(w / 2, -h / 2), at(w / 2, h / 2), at(-w / 2, h / 2)]
    }

    /// Axis-aligned bounding box in normalised frame coordinates.
    var normalisedBounds: (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        let c = corners
        return (c.map { $0.x }.min()! / aspect, c.map { $0.y }.min()!, c.map { $0.x }.max()! / aspect, c.map { $0.y }.max()!)
    }

    /// Where a point of the frame (height units) falls in the region: (0,0) top-left ... (1,1)
    /// bottom-right of what is shown.
    func relative(_ p: Point2) -> Point2 {
        let c = cos(angle), s = sin(angle)
        let ox = p.x - cx, oy = p.y - cy
        // Rotate by -angle to get into the region's own axes.
        return Point2((ox * c + oy * s) / w + 0.5, (-ox * s + oy * c) / h + 0.5)
    }
}

enum Framing {
    /// The part of the frame (reader's orientation) to show for the chosen target.
    ///
    /// - No page found: the whole frame.
    /// - One page only (no gutter): that page, whichever side is chosen.
    /// - With `rectify`, the view is turned to follow the page's measured rotation.
    /// - With no rotation, a page cut off by the frame edge shows what is visible (clamped).
    /// - `auto` must be resolved by the caller to left/right/both first.
    static func region(for model: PageModel?, target: PageTarget, rectify: Bool = false,
                       frameAspect: Double = 16.0 / 9, margin: Double = 0.03, minimumSize: Double = 0.25) -> ViewRegion {
        guard let m = model else { return .full(aspect: frameAspect) }
        let a = m.aspect
        let quad: Quad
        var estimate: AngleEstimate?
        switch target {
        case .left:  quad = m.left ?? m.spread;  estimate = m.left == nil ? m.angleSpread : m.angleLeft
        case .right: quad = m.right ?? m.spread; estimate = m.right == nil ? m.angleSpread : m.angleRight
        case .both, .auto: quad = m.spread;      estimate = m.angleSpread
        }

        // Rotation to undo: trusted estimates only, within the allowed range.
        var degrees = 0.0
        if rectify, let e = estimate, e.confidence >= 0.3 {
            degrees = max(-PageAngle.maxDegrees, min(PageAngle.maxDegrees, e.degrees))
        }
        let alpha = degrees * .pi / 180

        // Bounding box of the page in the turned frame.
        let pts = quad.corners.map { Point2($0.x * a, $0.y) }
        let c = Point2(pts.map { $0.x }.reduce(0, +) / 4, pts.map { $0.y }.reduce(0, +) / 4)
        let cs = cos(alpha), sn = sin(alpha)
        let local = pts.map { p -> Point2 in
            let ox = p.x - c.x, oy = p.y - c.y
            return Point2(ox * cs + oy * sn, -ox * sn + oy * cs)
        }
        var minX = local.map { $0.x }.min()!, maxX = local.map { $0.x }.max()!
        var minY = local.map { $0.y }.min()!, maxY = local.map { $0.y }.max()!
        let padX = (maxX - minX) * margin, padY = (maxY - minY) * margin
        minX -= padX; maxX += padX; minY -= padY; maxY += padY
        var w = max(maxX - minX, minimumSize), h = max(maxY - minY, minimumSize)
        let mx = (minX + maxX) / 2, my = (minY + maxY) / 2
        var cx = c.x + mx * cs - my * sn, cy = c.y + mx * sn + my * cs

        if abs(degrees) < 0.5 {
            // Unturned: keep inside the frame, sliding rather than shrinking.
            w = min(w, a); h = min(h, 1)
            cx = max(w / 2, min(a - w / 2, cx)); cy = max(h / 2, min(1 - h / 2, cy))
        }
        return ViewRegion(cx: cx, cy: cy, w: w, h: h, angle: alpha, aspect: a)
    }
}

/// Eases the displayed region toward its target, so changes of page (or of the
/// detected outline) glide rather than jump, and detection noise is not visible.
final class RegionAnimator {
    /// Time constant of the approach, in seconds (roughly a fifth of the settling time).
    var timeConstant = 0.07
    /// A new target that differs from the current one by less than this (height units) is ignored...
    var deadband = 0.012
    /// ...as is a turn smaller than this (radians, about half a degree).
    var angleDeadband = 0.009

    private(set) var current: ViewRegion
    private(set) var target: ViewRegion

    init(initial: ViewRegion = .full(aspect: 16.0 / 9)) { current = initial; target = initial }

    func setTarget(_ r: ViewRegion) {
        let d = r.difference(to: target)
        if d.geometry >= deadband || d.angle >= angleDeadband { target = r }
    }

    /// Advances by `dt` seconds and returns the region to draw.
    @discardableResult
    func step(_ dt: Double) -> ViewRegion {
        let k = 1 - exp(-max(0, dt) / timeConstant)
        current = current.lerp(to: target, k)
        return current
    }

    /// Jump straight to the target (no animation).
    func snap() { current = target }
}
