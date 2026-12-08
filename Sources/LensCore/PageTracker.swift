import Foundation

/// The analyzer's current belief about the page(s) in view, smoothed over time.
struct PageModel {
    var spread: Quad
    var hull: [Point2]
    var confidence: Double
    var aspect: Double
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
    @discardableResult
    func update(_ result: SpreadResult?, at time: Double) -> PageModel? {
        guard let r = result, r.confidence >= minConfidence else {
            return expireIfStale(at: time)
        }
        let measured = PageModel(spread: r.spread, hull: r.hull, confidence: r.confidence, aspect: r.aspect)

        guard var current = model else {
            model = measured; lastAccepted = time; resetCandidate()
            return model
        }

        if current.spread.distance(to: measured.spread) <= jumpThreshold {
            current.spread = current.spread.lerp(to: measured.spread, smoothing)
            current.hull = measured.hull
            current.confidence = measured.confidence
            current.aspect = measured.aspect
            model = current; lastAccepted = time; resetCandidate()
            return model
        }

        // A jump: ignore it unless the same new layout keeps appearing.
        if let c = candidate, c.spread.distance(to: measured.spread) <= jumpThreshold {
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
