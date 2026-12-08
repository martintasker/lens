import Foundation

/// Which part of the book to show.
enum PageTarget: String, CaseIterable {
    case left, both, right, auto

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// A rectangular part of the frame, in normalised coordinates (y down).
struct Region: Equatable {
    var minX: Double, minY: Double, maxX: Double, maxY: Double

    static let full = Region(minX: 0, minY: 0, maxX: 1, maxY: 1)

    var width: Double { maxX - minX }
    var height: Double { maxY - minY }
    var centre: Point2 { Point2((minX + maxX) / 2, (minY + maxY) / 2) }

    /// The same region seen from the other side of a 180-degree turn.
    func turned180() -> Region { Region(minX: 1 - maxX, minY: 1 - maxY, maxX: 1 - minX, maxY: 1 - minY) }

    func lerp(to o: Region, _ t: Double) -> Region {
        Region(minX: minX + (o.minX - minX) * t, minY: minY + (o.minY - minY) * t,
               maxX: maxX + (o.maxX - maxX) * t, maxY: maxY + (o.maxY - maxY) * t)
    }

    /// Largest difference in any edge.
    func maxDifference(to o: Region) -> Double {
        max(abs(minX - o.minX), abs(minY - o.minY), abs(maxX - o.maxX), abs(maxY - o.maxY))
    }

    /// Grown by a fraction of its own size on every side, then limited to the frame.
    func padded(_ f: Double) -> Region {
        Region(minX: minX - width * f, minY: minY - height * f, maxX: maxX + width * f, maxY: maxY + height * f).clamped()
    }

    func clamped() -> Region {
        Region(minX: max(0, min(1, minX)), minY: max(0, min(1, minY)), maxX: max(0, min(1, maxX)), maxY: max(0, min(1, maxY)))
    }

    /// Grown about its centre so it is at least `size` across in each direction (within the frame).
    func atLeast(_ size: Double) -> Region {
        var r = self
        if r.width < size { let c = r.centre.x; r.minX = c - size / 2; r.maxX = c + size / 2 }
        if r.height < size { let c = r.centre.y; r.minY = c - size / 2; r.maxY = c + size / 2 }
        // Slide back inside the frame rather than shrinking.
        if r.minX < 0 { r.maxX -= r.minX; r.minX = 0 }
        if r.maxX > 1 { r.minX -= r.maxX - 1; r.maxX = 1 }
        if r.minY < 0 { r.maxY -= r.minY; r.minY = 0 }
        if r.maxY > 1 { r.minY -= r.maxY - 1; r.maxY = 1 }
        return r.clamped()
    }

    static func bounding(_ q: Quad) -> Region {
        let b = q.bounds
        return Region(minX: b.minX, minY: b.minY, maxX: b.maxX, maxY: b.maxY)
    }
}

enum Framing {
    /// The part of the frame (reader's orientation) to show for the chosen target.
    ///
    /// - No page found: the whole frame.
    /// - One page only (no gutter): that page, whichever side is chosen.
    /// - A page cut off by the frame edge shows what is visible (the region is clamped).
    /// - `auto` is the page most in focus; until the focus map exists it shows both.
    static func region(for model: PageModel?, target: PageTarget, margin: Double = 0.03,
                       minimumSize: Double = 0.25) -> Region {
        guard let m = model else { return .full }
        let quad: Quad
        switch target {
        case .left:  quad = m.left ?? m.spread
        case .right: quad = m.right ?? m.spread
        case .both, .auto: quad = m.spread
        }
        return Region.bounding(quad).padded(margin).atLeast(minimumSize)
    }
}

/// Eases the displayed region toward its target, so changes of page (or of the
/// detected outline) glide rather than jump, and detection noise is not visible.
final class RegionAnimator {
    /// Time constant of the approach, in seconds (roughly a fifth of the settling time).
    var timeConstant = 0.07
    /// A new target that differs from the current one by less than this is ignored.
    var deadband = 0.012

    private(set) var current: Region
    private(set) var target: Region

    init(initial: Region = .full) { current = initial; target = initial }

    func setTarget(_ r: Region) {
        if r.maxDifference(to: target) >= deadband { target = r }
    }

    /// Advances by `dt` seconds and returns the region to draw.
    @discardableResult
    func step(_ dt: Double) -> Region {
        let k = 1 - exp(-max(0, dt) / timeConstant)
        current = current.lerp(to: target, k)
        return current
    }

    /// Jump straight to the target (no animation).
    func snap() { current = target }
}
