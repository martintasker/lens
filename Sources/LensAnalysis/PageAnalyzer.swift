import CoreVideo
import Foundation

/// Runs page detection off the main thread at a modest rate and publishes the
/// latest smoothed model. The display never waits for it: it just reads `model`.
final class PageAnalyzer {
    /// Supplies the newest raw camera frame (called on the analyzer's queue).
    var frameProvider: (() -> CVPixelBuffer?)?

    private let queue = DispatchQueue(label: "lens.analysis", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private let tracker = PageTracker()
    private let lock = NSLock()
    private var published: PageModel?

    /// Analysis rate in Hz.
    var rate = 10.0

    var model: PageModel? {
        lock.lock(); defer { lock.unlock() }
        return published
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1 / rate)
        t.setEventHandler { [weak self] in self?.step() }
        t.resume()
        timer = t
    }

    func stop() { timer?.cancel(); timer = nil }

    private func step() {
        guard let buffer = frameProvider?(), let frame = AnalysisFrame(pixelBuffer: buffer) else {
            publish(tracker.update(nil, at: ProcessInfo.processInfo.systemUptime))
            return
        }
        let result = PageDetector.detectSpread(frame.rgba)
        publish(tracker.update(result, at: ProcessInfo.processInfo.systemUptime))
    }

    private func publish(_ m: PageModel?) {
        lock.lock(); published = m; lock.unlock()
    }
}
