import AppKit

/// Debug drawing (page outline, spread quad) over the Metal view. Pure layers, so it
/// costs nothing when hidden.
final class OverlayView: NSView {
    private let hullLayer = CAShapeLayer()
    private let quadLayer = CAShapeLayer()
    private let gutterLayer = CAShapeLayer()
    private let leftLayer = CAShapeLayer()
    private let rightLayer = CAShapeLayer()
    private let label = CATextLayer()

    var rotated180 = true
    /// The part of the displayed image currently shown (display coordinates).
    var region = ViewRegion.full(aspect: 16.0 / 9)
    /// When the page is shown flattened the camera-frame outlines no longer line up with the view.
    var hideShapes = false
    /// For auto mode: the page currently chosen.
    var autoChoice: PageTarget?
    private let clipLayer = CAShapeLayer()
    /// Holds the outlines, clipped to the picture; the label sits outside it.
    private let shapes = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = nil
        layer?.addSublayer(shapes)
        let blue = NSColor(calibratedRed: 0.2, green: 0.55, blue: 1, alpha: 1)
        for (l, color, width) in [(hullLayer, NSColor.yellow, CGFloat(1.5)), (quadLayer, NSColor.red, CGFloat(2)),
                                  (leftLayer, blue, CGFloat(3)), (rightLayer, NSColor.magenta, CGFloat(3)),
                                  (gutterLayer, NSColor.white, CGFloat(3))] {
            l.fillColor = nil; l.strokeColor = color.cgColor; l.lineWidth = width; l.lineJoin = .round
            shapes.addSublayer(l)
        }
        label.fontSize = 14; label.foregroundColor = NSColor.white.cgColor
        label.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        label.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        layer?.addSublayer(label)
        shapes.mask = clipLayer
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Clicks and keys pass through to the view underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ model: PageModel?) {
        guard let model = model else {
            for l in [hullLayer, quadLayer, gutterLayer, leftLayer, rightLayer] { l.path = nil }
            label.string = " no page "; label.frame = CGRect(x: 12, y: bounds.height - 30, width: 90, height: 20)
            return
        }
        func path(_ pts: [Point2]) -> CGPath {
            let p = CGMutablePath()
            for (i, pt) in pts.enumerated() {
                let v = viewPoint(forReaderPoint: pt, region: region, viewWidth: Double(bounds.width),
                                  viewHeight: Double(bounds.height), rotated180: rotated180)
                let cg = CGPoint(x: v.x, y: v.y)
                i == 0 ? p.move(to: cg) : p.addLine(to: cg)
            }
            p.closeSubpath()
            return p
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // Draw only over the picture, not the bars around it.
        let fit = fitRect(contentAspect: region.regionAspect,
                          viewWidth: Double(bounds.width), viewHeight: Double(bounds.height))
        shapes.frame = bounds
        clipLayer.frame = bounds
        clipLayer.path = CGPath(rect: CGRect(x: fit.x, y: fit.y, width: fit.width, height: fit.height), transform: nil)
        if hideShapes {
            for l in [hullLayer, quadLayer, gutterLayer, leftLayer, rightLayer] { l.path = nil }
        } else {
            hullLayer.path = path(model.hull)
        quadLayer.path = path(model.spread.corners)
        leftLayer.path = model.left.map { path($0.corners) }
        rightLayer.path = model.right.map { path($0.corners) }
        gutterLayer.path = model.gutter.map { path([$0.top, $0.bottom]) }
        }
        var text = String(format: model.gutter == nil ? " one page  conf %.2f " : " spread  conf %.2f ", model.confidence)
        if let l = model.focusLeft, let r = model.focusRight {
            text += String(format: " focus L %.2f R %.2f ", l, r)
            if let c = autoChoice { text += " auto: \(c.rawValue) " }
        }
        if let a = model.angleSpread {
            func f(_ e: AngleEstimate?) -> String { e.map { String(format: "%+.1f", $0.degrees) } ?? "-" }
            text += " angle " + f(a) + " (L " + f(model.angleLeft) + " R " + f(model.angleRight) + ") "
        }
        label.string = text
        label.frame = CGRect(x: 12, y: bounds.height - 30, width: 640, height: 20)
        CATransaction.commit()
    }
}
