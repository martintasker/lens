import MetalKit
import CoreVideo

/// Draws the camera frame into an MTKView, aspect-correct.
final class Renderer: NSObject, MTKViewDelegate {
    /// Supplies the newest camera frame; called once per draw on the main thread.
    var frameProvider: (() -> CVPixelBuffer?)?

    var rotate180 = true
    var invert = false

    /// Must match `Uniforms` in Shaders.swift.
    private struct Uniforms {
        var scale: SIMD2<Float>
        var rotate180: Float
        var invert: Float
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
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }

        if let buffer = frameProvider?(), let tex = texture(from: buffer) {
            let w = viewSize.width > 0 ? viewSize.width : view.drawableSize.width
            let h = viewSize.height > 0 ? viewSize.height : view.drawableSize.height
            let imageAspect = Float(tex.width) / Float(tex.height)
            let viewAspect = Float(w / h)
            // Fit the image inside the view, preserving aspect ratio.
            let scale = imageAspect > viewAspect
                ? SIMD2<Float>(1, viewAspect / imageAspect)
                : SIMD2<Float>(imageAspect / viewAspect, 1)
            var uniforms = Uniforms(scale: scale, rotate180: rotate180 ? 1 : 0, invert: invert ? 1 : 0)
            enc.setRenderPipelineState(pipeline)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 0)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 0)
            enc.setFragmentTexture(tex, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}
