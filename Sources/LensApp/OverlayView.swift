import AppKit

/// Debug drawing (page outline, spread quad) over the Metal view. Pure layers, so it
/// costs nothing when hidden.
final class OverlayView: NSView {
    private let hullLayer = CAShapeLayer()
    private let quadLayer = CAShapeLayer()
    private let label = CATextLayer()

    var rotated180 = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = nil
        for (l, color, width) in [(hullLayer, NSColor.yellow, CGFloat(1.5)), (quadLayer, NSColor.red, CGFloat(3))] {
            l.fillColor = nil; l.strokeColor = color.cgColor; l.lineWidth = width; l.lineJoin = .round
            layer?.addSublayer(l)
        }
        label.fontSize = 14; label.foregroundColor = NSColor.white.cgColor
        label.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        label.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        layer?.addSublayer(label)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Clicks and keys pass through to the view underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ model: PageModel?) {
        guard let model = model else {
            hullLayer.path = nil; quadLayer.path = nil
            label.string = " no page "; label.frame = CGRect(x: 12, y: bounds.height - 30, width: 90, height: 20)
            return
        }
        func path(_ pts: [Point2]) -> CGPath {
            let p = CGMutablePath()
            for (i, pt) in pts.enumerated() {
                let v = viewPoint(forReaderPoint: pt, contentAspect: model.aspect, viewWidth: Double(bounds.width),
                                  viewHeight: Double(bounds.height), rotated180: rotated180)
                let cg = CGPoint(x: v.x, y: v.y)
                i == 0 ? p.move(to: cg) : p.addLine(to: cg)
            }
            p.closeSubpath()
            return p
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        hullLayer.path = path(model.hull)
        quadLayer.path = path(model.spread.corners)
        label.string = String(format: " page  conf %.2f ", model.confidence)
        label.frame = CGRect(x: 12, y: bounds.height - 30, width: 170, height: 20)
        CATransaction.commit()
    }
}
