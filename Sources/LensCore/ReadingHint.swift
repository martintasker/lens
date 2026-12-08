import Foundation

/// After scrolling through a page, the part of the new view that was already on screen is
/// washed out for a moment, with a soft edge towards where the old view ended, so the eye
/// can find where it left off. The hint is anchored to the page (not the screen), so it stays
/// on the same words while the view glides.
struct ReadingHint: Equatable {
    /// Origin and unit "page down" direction, in frame-height units (the frame the regions use).
    var origin: Point2
    var axis: Point2
    /// Distance along `axis` from `origin` of the edge of the previous view.
    var boundary: Double
    /// Width of the soft edge, in the same units.
    var band: Double
    /// True when the already-seen content is on the small side of the boundary (scrolled down).
    var dimLess: Bool

    /// Seconds at full strength, then seconds of fade to nothing.
    static let hold = 1.2
    static let fade = 1.3

    /// How strongly the hint shows `elapsed` seconds after the scroll (1 ... 0).
    static func strength(elapsed: Double) -> Double {
        if elapsed < 0 { return 0 }
        if elapsed <= hold { return 1 }
        return max(0, 1 - (elapsed - hold) / fade)
    }

    static func isFinished(elapsed: Double) -> Bool { elapsed >= hold + fade }

    /// The hint for scrolling from one view of a page to another (same width and turn).
    /// Nil when the views do not overlap enough to matter.
    static func forScroll(from old: ViewRegion, to new: ViewRegion) -> ReadingHint? {
        let axis = Point2(-sin(new.angle), cos(new.angle))
        let origin = Point2(new.cx, new.cy)
        // Where the old view's centre lies along the page's down direction, relative to the new view's.
        let shift = (old.cx - new.cx) * axis.x + (old.cy - new.cy) * axis.y
        guard abs(shift) > 1e-6 else { return nil }
        let down = shift < 0                      // the old view was higher up the page
        let overlap = max(0, (old.h + new.h) / 2 - abs(shift))
        guard overlap > 0.02 * new.h else { return nil }
        let boundary = down ? shift + old.h / 2 : shift - old.h / 2
        let band = max(0.05 * new.h, 0.7 * overlap)
        return ReadingHint(origin: origin, axis: axis, boundary: boundary, band: band, dimLess: down)
    }

    /// The same hint seen in the display frame when the picture is shown turned through 180
    /// degrees from the reader's frame (neutral mode off): points and the axis flip together, so
    /// the distance along the axis, and with it the boundary, is unchanged.
    func turned180(aspect: Double) -> ReadingHint { turned180(width: aspect, height: 1) }

    /// As above, for a page of the given size turned about its own centre (flattened view).
    func turned180(width: Double, height: Double) -> ReadingHint {
        var h = self
        h.origin = Point2(width - origin.x, height - origin.y)
        h.axis = Point2(-axis.x, -axis.y)
        return h
    }

    /// 0...1: how much the point `p` (height units) is washed out at full strength.
    /// (The shader evaluates the same formula.)
    func amount(at p: Point2) -> Double {
        let s = (p.x - origin.x) * axis.x + (p.y - origin.y) * axis.y
        func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
            let t = max(0, min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t)
        }
        return dimLess ? 1 - smoothstep(boundary - band, boundary, s) : smoothstep(boundary, boundary + band, s)
    }
}
