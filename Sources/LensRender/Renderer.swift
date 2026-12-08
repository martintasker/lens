import MetalKit
import CoreVideo

/// Draws the camera frame into an MTKView, aspect-correct.
final class Renderer: NSObject, MTKViewDelegate {
    /// Supplies the newest camera frame; called once per draw on the main thread.
    var frameProvider: (() -> CVPixelBuffer?)?

    var rotate180 = true
    var invert = false
    var binarize = false
    /// Flattened brightness (paper = 1) below which a pixel becomes ink.
    var binarizeThreshold: Float = 0.78
    /// Which part of the page region to binarize: nil = all of it, otherwise one page,
    /// split along the gutter line (reader's frame, normalised).
    var pageSide: (left: Bool, gutterTop: Point2, gutterBottom: Point2)?

    /// Maps from the analyzer; uploaded only when they change.
    func setMaps(_ maps: AnalysisMaps?) {
        guard let maps = maps else { hasMaps = false; return }
        hasMaps = true
        guard maps.version != uploadedMapsVersion else { return }
        uploadedMapsVersion = maps.version
        mapsTexture.replace(region: MTLRegionMake2D(0, 0, AnalysisMaps.width, AnalysisMaps.height), mipmapLevel: 0,
                            withBytes: maps.rgba, bytesPerRow: AnalysisMaps.width * 4)
    }
    /// The reading hint to show (in the display frame) and when it began; fades out by itself.
    var readingHint: (hint: ReadingHint, start: CFTimeInterval)?

    /// Dewarp: the flattening mesh(es) for the page(s) shown; nil shows the picture as photographed.
    /// Uploaded to a texture only when the meshes change.
    func setWarp(_ plan: WarpPlan?) {
        warpPlan = plan
        guard let plan = plan, let first = plan.meshes.first else { return }
        let width = plan.meshes.count * (first.nx + 1), height = first.ny + 1
        if warpTexture.width != width || warpTexture.height != height {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg32Float, width: width, height: height, mipmapped: false)
            guard let t = device.makeTexture(descriptor: d) else { return }
            warpTexture = t; uploadedWarpVersion = -1
        }
        guard plan.version != uploadedWarpVersion else { return }
        uploadedWarpVersion = plan.version
        var floats = [Float](); floats.reserveCapacity(width * height * 2)
        for j in 0..<height { for mesh in plan.meshes { for i in 0...first.nx {
            let p = mesh.point(i, j); floats.append(Float(p.x)); floats.append(Float(p.y))
        } } }
        warpTexture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: floats, bytesPerRow: width * 8)
    }
    private var warpPlan: WarpPlan?
    private var warpTexture: MTLTexture
    private var uploadedWarpVersion = -1

    private var hasMaps = false
    private var uploadedMapsVersion = -1
    private let mapsTexture: MTLTexture

    /// Where the view should be heading, in display coordinates (see `Region`). The shown
    /// region eases toward it each frame.
    var targetRegion: ViewRegion {
        get { animator.target }
        set { animator.setTarget(newValue) }
    }
    /// The region being drawn right now.
    var displayedRegion: ViewRegion { animator.current }
    private let animator = RegionAnimator()
    private var lastDraw: CFTimeInterval = CACurrentMediaTime()

    /// Must match `Uniforms` in Shaders.swift.
    private struct Uniforms {
        var scale: SIMD2<Float>
        var rotate180: Float
        var invert: Float
        var region: SIMD4<Float>
        var binarize: Float
        var threshold: Float
        var hasMaps: Float
        var side: Float
        var gutterA: SIMD2<Float>
        var gutterB: SIMD2<Float>
        var rot: SIMD2<Float>
        var frameAspect: Float
        var pad: Float = 0
        var hintOrigin: SIMD2<Float> = .zero
        var hintAxis: SIMD2<Float> = .zero
        var hintBoundary: Float = 0
        var hintBand: Float = 1
        var hintStrength: Float = 0
        var hintDimLess: Float = 0
        var warp: SIMD4<Float> = .zero
        var warpSize: SIMD2<Float> = .zero
        var pad2: SIMD2<Float> = .zero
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
        let md = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: AnalysisMaps.width,
                                                          height: AnalysisMaps.height, mipmapped: false)
        guard let mt = device.makeTexture(descriptor: md) else { return nil }
        mapsTexture = mt
        let wd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg32Float, width: 1, height: 1, mipmapped: false)
        guard let wt = device.makeTexture(descriptor: wd) else { return nil }
        warpTexture = wt

        // Shaders are compiled from source at launch: the Metal toolchain is not installed.
        let library: MTLLibrary
        do { library = try device.makeLibrary(source: Shaders.source, options: nil) }
        catch { print("Failed to compile shaders: \(error)"); return nil }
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
        let imageAspect = Float(r.regionAspect)
        let viewAspect = Float(size.width / size.height)
        // Fit the region inside the view, preserving aspect ratio.
        let scale = imageAspect > viewAspect
            ? SIMD2<Float>(1, viewAspect / imageAspect)
            : SIMD2<Float>(imageAspect / viewAspect, 1)
        var uniforms = Uniforms(scale: scale, rotate180: rotate180 ? 1 : 0, invert: invert ? 1 : 0,
                                region: SIMD4<Float>(Float(r.cx), Float(r.cy), Float(r.w), Float(r.h)),
                                binarize: binarize ? 1 : 0, threshold: binarizeThreshold, hasMaps: hasMaps ? 1 : 0,
                                side: pageSide.map { $0.left ? 1 : 2 } ?? 0,
                                gutterA: pageSide.map { SIMD2<Float>(Float($0.gutterTop.x), Float($0.gutterTop.y)) } ?? .zero,
                                gutterB: pageSide.map { SIMD2<Float>(Float($0.gutterBottom.x), Float($0.gutterBottom.y)) } ?? .zero,
                                rot: SIMD2<Float>(Float(cos(r.angle)), Float(sin(r.angle))),
                                frameAspect: Float(tex.width) / Float(tex.height))
        if let (hint, start) = readingHint {
            let strength = ReadingHint.strength(elapsed: CACurrentMediaTime() - start)
            uniforms.hintOrigin = SIMD2<Float>(Float(hint.origin.x), Float(hint.origin.y))
            uniforms.hintAxis = SIMD2<Float>(Float(hint.axis.x), Float(hint.axis.y))
            uniforms.hintBoundary = Float(hint.boundary)
            uniforms.hintBand = Float(hint.band)
            uniforms.hintStrength = Float(strength)
            uniforms.hintDimLess = hint.dimLess ? 1 : 0
        }
        if let plan = warpPlan, let first = plan.meshes.first {
            uniforms.warp = SIMD4<Float>(Float(plan.meshes.count), Float(first.nx), Float(first.ny), 1)
            uniforms.warpSize = SIMD2<Float>(Float(plan.flatWidth), Float(plan.flatHeight))
        }
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 0)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.setFragmentTexture(mapsTexture, index: 1)
        enc.setFragmentTexture(warpTexture, index: 2)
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
