import MetalKit

/// Draws into an MTKView. For now just clears to a solid colour.
final class Renderer: NSObject, MTKViewDelegate {
    private let queue: MTLCommandQueue

    init?(view: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return nil }
        self.queue = queue
        super.init()
        view.device = device
        view.clearColor = MTLClearColor(red: 0.1, green: 0.2, blue: 0.35, alpha: 1)
        view.delegate = self
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}
