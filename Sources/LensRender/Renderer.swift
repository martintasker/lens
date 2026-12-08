import MetalKit
import CoreVideo

/// Draws the camera frame into an MTKView, aspect-correct.
final class Renderer: NSObject, MTKViewDelegate {
    /// Supplies the newest camera frame; called once per draw on the main thread.
    var frameProvider: (() -> CVPixelBuffer?)?

    var rotate180 = true
    var invert = false

    /// Where the view should be heading, in display coordinates (see `Region`). The shown
    /// region eases toward it each frame.
    var targetRegion: Region {
        get { animator.target }
        set { animator.setTarget(newValue) }
    }
    /// The region being drawn right now.
    var displayedRegion: Region { animator.current }
    private let animator = RegionAnimator()
    private var lastDraw: CFTimeInterval = CACurrentMediaTime()

    /// Must match `Uniforms` in Shaders.swift.
    private struct Uniforms {
        var scale: SIMD2<Float>
        var rotate180: Float
        var invert: Float
        var region: SIMD4<Float>
    }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var textureCache: CVMetalTextureCache?
    private var viewSize = CGSize(width: 1, height: 1)

    init?(view: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)

        // Shaders are compiled from source at launch: the Metal toolchain is not installed.
        guard let library = try? device.makeLibrary(source: Shaders.source, options: nil) else {
            print("Failed to compile shaders"); return nil
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "vertexMain")
        desc.fragmentFunction = library.makeFunction(name: "fragmentMain")
        desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }
        self.pipeline = pipeline

        super.init()
        view.device = device
        view.clearColor = MTLClearColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 1)
        view.delegate = self
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { viewSize = size }

    private func texture(from buffer: CVPixelBuffer) -> MTLTexture? {
        guard let cache = textureCache else { return nil }
        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            nil, cache, buffer, nil, .bgra8Unorm,
            CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &cvTexture)
        guard status == kCVReturnSuccess, let t = cvTexture else { return nil }
        return CVMetalTextureGetTexture(t)
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        animator.step(min(0.1, now - lastDraw))
        lastDraw = now
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        encode(into: enc, size: viewSize.width > 0 ? viewSize : view.drawableSize)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    /// Draws the current frame with the current options.
    private func encode(into enc: MTLRenderCommandEncoder, size: CGSize) {
        guard let buffer = frameProvider?(), let tex = texture(from: buffer) else { return }
        let r = animator.current
        // Aspect of the shown region in source pixels.
        let imageAspect = Float(tex.width) / Float(tex.height) * Float(r.width / r.height)
        let viewAspect = Float(size.width / size.height)
        // Fit the region inside the view, preserving aspect ratio.
        let scale = imageAspect > viewAspect
            ? SIMD2<Float>(1, viewAspect / imageAspect)
            : SIMD2<Float>(imageAspect / viewAspect, 1)
        var uniforms = Uniforms(scale: scale, rotate180: rotate180 ? 1 : 0, invert: invert ? 1 : 0,
                                region: SIMD4<Float>(Float(r.minX), Float(r.minY), Float(r.maxX), Float(r.maxY)))
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 0)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    /// Lets the region animation finish (for headless runs that never draw to a window).
    func settleAnimation() { animator.step(10); }

    /// Renders the processed view offscreen at the given pixel size and returns it.
    /// Used for tests and (later) for processed-view snapshots.
    func renderImage(width: Int, height: Int) -> CGImage? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = [.renderTarget]
        desc.storageMode = .shared
        guard let target = device.makeTexture(descriptor: desc) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let cmd = queue.makeCommandBuffer(), let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encode(into: enc, size: CGSize(width: width, height: height))
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
