import Foundation

/// How far a page is turned from upright, in degrees, clockwise on screen (y down):
/// text lines running down to the right give a positive angle.
struct AngleEstimate {
    var degrees: Double
    /// 0...1: how much to trust it.
    var confidence: Double
}

enum PageAngle {
    /// Largest correction rectify may apply (the requirement allows 130-230 degrees in all,
    /// which is 180 +/- 50).
    static let maxDegrees = 50.0

    /// Dominant text-line direction of a set of ink points (analysis pixels), by projection
    /// profile: lines are straight bands of ink, so at the right angle the points projected
    /// onto the line normal pile up in narrow peaks, one per line.
    static func textAngle(ink: [Point2], maxDegrees: Double = maxDegrees) -> AngleEstimate? {
        guard ink.count >= 300 else { return nil }

        // Bins this wide (analysis pixels) average out the pixel lattice, whose diagonal
        // alignments would otherwise fake peaks near 45 degrees; samples are shared between
        // neighbouring bins linearly for the same reason.
        let binWidth = 1.5

        func score(_ degrees: Double) -> Double {
            let a = degrees * .pi / 180
            let s = sin(a), c = cos(a)
            // Normal to the lines is (-sin, cos); project and histogram.
            var lo = Double.infinity, hi = -Double.infinity
            var u = [Double](); u.reserveCapacity(ink.count)
            for p in ink { let v = -p.x * s + p.y * c; u.append(v); lo = min(lo, v); hi = max(hi, v) }
            var bins = [Double](repeating: 0, count: Int((hi - lo) / binWidth) + 3)
            for v in u {
                let f = (v - lo) / binWidth
                let i = Int(f), w = f - Double(i)
                bins[i] += 1 - w; bins[i + 1] += w
            }
            return bins.reduce(0) { $0 + $1 * $1 }
        }

        // Coarse search, then refine around the best.
        var scores: [(Double, Double)] = []
        var d = -maxDegrees
        while d <= maxDegrees { scores.append((d, score(d))); d += 1 }
        guard let coarse = scores.max(by: { $0.1 < $1.1 }) else { return nil }
        var best = coarse
        d = coarse.0 - 1
        while d <= coarse.0 + 1 { let s = score(d); if s > best.1 { best = (d, s) }; d += 0.2 }

        // Confidence: how far the best angle stands above a typical angle.
        let sorted = scores.map { $0.1 }.sorted()
        let median = sorted[sorted.count / 2]
        guard best.1 > 0 else { return nil }
        // A best angle at the edge of the search range means the score was still climbing:
        // something other than text lines (a crease, a page edge) is dominating.
        guard abs(best.0) < maxDegrees - 1 else { return nil }
        let confidence = max(0, min(1, (best.1 - median) / best.1 * 2))
        return AngleEstimate(degrees: best.0, confidence: confidence)
    }

    /// Rotation implied by the page outline: the mean direction of the top and bottom edges
    /// and (turned a quarter) of the left and right edges.
    static func edgeAngle(_ q: Quad, aspect: Double) -> AngleEstimate {
        // Work in isotropic units (x scaled by the frame aspect).
        func p(_ i: Int) -> Point2 { Point2(q.corners[i].x * aspect, q.corners[i].y) }
        func deg(_ r: Double) -> Double { r * 180 / .pi }
        let top = atan2(p(1).y - p(0).y, p(1).x - p(0).x)
        let bottom = atan2(p(2).y - p(3).y, p(2).x - p(3).x)
        let left = atan2(-(p(3).x - p(0).x), p(3).y - p(0).y)
        let right = atan2(-(p(2).x - p(1).x), p(2).y - p(1).y)
        let angles = [top, bottom, left, right].map(deg)
        let mean = angles.reduce(0, +) / 4
        // Edges that disagree (a curled or oddly-fitted page) make a poor estimate.
        let spread = (angles.map { abs($0 - mean) }.max() ?? 0)
        return AngleEstimate(degrees: mean, confidence: max(0, min(1, 1 - spread / 15)))
    }

    /// The best available estimate: text lines when they are clear and the page outline does
    /// not flatly contradict them, otherwise the outline. (Text lines are the more precise cue,
    /// but can lock on to a spurious structure; the outline is coarse but never wild.)
    static func best(ink: [Point2], quad: Quad, aspect: Double) -> AngleEstimate {
        let edge = edgeAngle(quad, aspect: aspect)
        guard let t = textAngle(ink: ink), t.confidence >= 0.35 else { return edge }
        if edge.confidence >= 0.4 && abs(t.degrees - edge.degrees) > maxDisagreement { return edge }
        return t
    }

    /// Largest difference (degrees) between the text and outline estimates for the text to be believed.
    static let maxDisagreement = 12.0
}
