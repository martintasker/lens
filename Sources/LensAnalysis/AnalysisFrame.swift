import CoreGraphics
import CoreImage
import CoreVideo
import ImageIO

/// A small copy of a camera frame prepared for analysis: already turned to the
/// reader's orientation (180 degrees from the raw image) and downscaled.
struct AnalysisFrame {
    let width: Int
    let height: Int
    let image: CGImage     // RGBA, reader's orientation
    let rgba: RGBAImage    // same pixels, in plain memory for the pure analysis code

    static let defaultWidth = 320

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    init?(pixelBuffer: CVPixelBuffer, width targetWidth: Int = defaultWidth) {
        self.init(ciImage: CIImage(cvPixelBuffer: pixelBuffer), width: targetWidth)
    }

    init?(cgImage: CGImage, width targetWidth: Int = defaultWidth) {
        self.init(ciImage: CIImage(cgImage: cgImage), width: targetWidth)
    }

    private init?(ciImage source: CIImage, width targetWidth: Int) {
        let extent = source.extent
        guard extent.width > 0 else { return nil }
        let scale = CGFloat(targetWidth) / extent.width
        let w = targetWidth, h = max(1, Int((extent.height * scale).rounded()))
        // Turn through 180 degrees and scale; Core Image's origin is bottom-left but
        // a 180-degree turn is the same in either convention.
        let transformed = source.oriented(.down).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        guard let image = Self.ciContext.createCGImage(
            transformed, from: rect, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        self.width = w; self.height = h; self.image = image

        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(image, in: rect)
            return true
        }
        guard ok else { return nil }
        self.rgba = RGBAImage(width: w, height: h, pixels: bytes)
    }

    static func load(path: String, width: Int = defaultWidth) -> AnalysisFrame? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return AnalysisFrame(cgImage: image, width: width)
    }
}
