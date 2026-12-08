import Foundation

/// The analyzer's current belief about the page(s) in view, smoothed over time.
struct PageModel {
    var spread: Quad
    var hull: [Point2]
    /// Present when the region is a two-page spread; then `left` and `right` are set too.
    var gutter: Gutter?
    var left: Quad?
    var right: Quad?
    /// Sharpness of each page (smoothed), when the spread was split.
    var focusLeft: Double?
    var focusRight: Double?
    /// Maps for binarising, smoothed over time.
    var maps: AnalysisMaps?
    /// Flattening meshes (smoothed).
    var meshLeft: DewarpMesh?
    var meshRight: DewarpMesh?
    var meshSpread: DewarpMesh?
    /// Rotation of the whole region and of each page (smoothed).
    var angleSpread: AngleEstimate?
    var angleLeft: AngleEstimate?
    var angleRight: AngleEstimate?
    var confidence: Double
    var aspect: Double

    /// How far this layout is from another (mean normalised corner movement), counting
    /// a two-page layout against a one-page layout as a very large change.
    func distance(to o: PageModel) -> Double {
        var d = spread.distance(to: o.spread)
        switch (gutter, o.gutter) {
        case let (a?, b?): d = max(d, a.distance(to: b))
        case (nil, nil): break
        default: d = max(d, 1)
        }
        return d
    }

    private static func blend(_ a: DewarpMesh?, _ b: DewarpMesh?, _ t: Double) -> DewarpMesh? {
        guard let a = a, let b = b else { return b }
        return a.blended(toward: b, t)
    }

    /// Angles are noisy frame to frame, so they are averaged more heavily than the geometry.
    private static func blend(_ a: AngleEstimate?, _ b: AngleEstimate?) -> AngleEstimate? {
        guard let a = a, let b = b else { return b }
        return AngleEstimate(degrees: a.degrees + (b.degrees - a.degrees) * 0.25,
                             confidence: a.confidence + (b.confidence - a.confidence) * 0.25)
    }

    func blended(toward m: PageModel, _ t: Double) -> PageModel {
        var r = m
        r.spread = spread.lerp(to: m.spread, t)
        if let g = gutter, let mg = m.gutter, let l = left, let ml = m.left, let rr = right, let mr = m.right {
            r.gutter = g.lerp(to: mg, t); r.left = l.lerp(to: ml, t); r.right = rr.lerp(to: mr, t)
        }
        // Sharpness is noisy frame to frame; average it more heavily than the geometry.
        if let a = maps, let b = m.maps { r.maps = a.blended(toward: b, 0.5) }
        r.meshLeft = Self.blend(meshLeft, m.meshLeft, 0.4)
        r.meshRight = Self.blend(meshRight, m.meshRight, 0.4)
        r.meshSpread = Self.blend(meshSpread, m.meshSpread, 0.4)
        r.angleSpread = Self.blend(angleSpread, m.angleSpread)
        r.angleLeft = Self.blend(angleLeft, m.angleLeft)
        r.angleRight = Self.blend(angleRight, m.angleRight)
        if let a = focusLeft, let b = m.focusLeft { r.focusLeft = a + (b - a) * 0.3 }
        if let a = focusRight, let b = m.focusRight { r.focusRight = a + (b - a) * 0.3 }
        return r
    }
}

/// Turns the stream of per-frame detections into a stable model: smooths small
/// changes, ignores isolated bad frames, re-locks when a new layout persists,
/// and holds the last good model through short dropouts.
final class PageTracker {
    /// Weight of a new measurement when blending (per analysis step).
    var smoothing = 0.4
    /// Mean corner movement (normalised units) beyond which a measurement is a "jump".
    var jumpThreshold = 0.08
    /// Consecutive consistent jumps needed before the model re-locks to the new layout.
    var relockCount = 3
    /// Seconds without an accepted measurement before the model is dropped.
    var dropAfter = 1.5
    /// Measurements below this confidence are ignored.
    var minConfidence = 0.4

    private(set) var model: PageModel?
    private var lastAccepted = 0.0
    private var candidate: PageModel?
    private var candidateCount = 0

    /// Feed one analysis result (nil = nothing found) taken at `time` seconds.
    private var version = 0

    @discardableResult
    func update(_ result: SpreadResult?, at time: Double) -> PageModel? {
        let m = step(result, at: time)
        if var mm = m, mm.maps != nil {
            version += 1
            mm.maps?.version = version
            mm.meshLeft?.version = version; mm.meshRight?.version = version; mm.meshSpread?.version = version
            model = mm; return mm
        }
        return m
    }

    private func step(_ result: SpreadResult?, at time: Double) -> PageModel? {
        guard let r = result, r.confidence >= minConfidence else {
            return expireIfStale(at: time)
        }
        let measured = PageModel(spread: r.spread, hull: r.hull, gutter: r.gutter, left: r.left, right: r.right,
                                 focusLeft: r.focusLeft, focusRight: r.focusRight, maps: r.maps, meshLeft: r.meshLeft, meshRight: r.meshRight, meshSpread: r.meshSpread, angleSpread: r.angleSpread, angleLeft: r.angleLeft, angleRight: r.angleRight, confidence: r.confidence, aspect: r.aspect)

        guard let current = model else {
            model = measured; lastAccepted = time; resetCandidate()
            return model
        }

        if current.distance(to: measured) <= jumpThreshold {
            model = current.blended(toward: measured, smoothing); lastAccepted = time; resetCandidate()
            return model
        }

        // A jump: ignore it unless the same new layout keeps appearing.
        if let c = candidate, c.distance(to: measured) <= jumpThreshold {
            candidateCount += 1
            candidate = measured
        } else {
            candidate = measured; candidateCount = 1
        }
        if candidateCount >= relockCount {
            model = measured; lastAccepted = time; resetCandidate()
            return model
        }
        return expireIfStale(at: time)
    }

    private func expireIfStale(at time: Double) -> PageModel? {
        if model != nil, time - lastAccepted > dropAfter { model = nil; resetCandidate() }
        return model
    }

    private func resetCandidate() { candidate = nil; candidateCount = 0 }
}
