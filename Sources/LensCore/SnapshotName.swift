import Foundation

/// File name for a saved frame, e.g. "lens-2026-12-08-140533-123.png".
/// Milliseconds keep rapid snapshots from overwriting each other.
func snapshotFilename(for date: Date, timeZone: TimeZone = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
    return "lens-\(formatter.string(from: date)).png"
}
