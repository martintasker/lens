import CoreImage
import CoreVideo
import Foundation

/// Saves raw camera frames (no rotation, inversion or other processing) as PNG.
enum Snapshot {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Lens")
    }

    private static let context = CIContext()
    private static let queue = DispatchQueue(label: "lens.snapshot")

    /// Writes the frame in the background; `completion` runs on the main queue
    /// with the saved file's URL, or an error description.
    static func saveRaw(_ buffer: CVPixelBuffer, completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async {
            let result: Result<URL, Error> = Result {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let url = directory.appendingPathComponent(snapshotFilename(for: Date()))
                let image = CIImage(cvPixelBuffer: buffer)
                try context.writePNGRepresentation(
                    of: image, to: url, format: .RGBA8,
                    colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
                return url
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
