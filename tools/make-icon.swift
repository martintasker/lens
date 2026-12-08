// Generates Resources/Lens.icns: a lens (ellipse, eccentricity 0.5) with a star
// at its left focus, in blues. Run via tools/make-icon.sh.
import CoreGraphics
import Foundation
import ImageIO

let rgb = CGColorSpaceCreateDeviceRGB()
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha])!
}
func gradient(_ stops: [(UInt32, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: stops.map { color($0.0) } as CFArray, locations: stops.map { $0.1 })!
}

func star(center c: CGPoint, outer: CGFloat, inner: CGFloat) -> CGPath {
    let p = CGMutablePath()
    for i in 0..<10 {
        let r = i % 2 == 0 ? outer : inner
        let angle = CGFloat.pi / 2 + CGFloat(i) * CGFloat.pi / 5
        let pt = CGPoint(x: c.x + r * cos(angle), y: c.y + r * sin(angle))
        i == 0 ? p.move(to: pt) : p.addLine(to: pt)
    }
    p.closeSubpath()
    return p
}

func render(size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(size) / 1024            // draw in a 1024 design space
    ctx.scaleBy(x: s, y: s)

    // Icon body: macOS-style rounded square with margin.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(bodyPath); ctx.setFillColor(color(0x0B2A6F)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bodyPath); ctx.clip()
    ctx.drawLinearGradient(gradient([(0x5BB0FF, 0), (0x1F5FD6, 0.55), (0x0A2468, 1)]),
                           start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // soft top sheen
    ctx.drawRadialGradient(CGGradient(colorsSpace: rgb, colors: [color(0xFFFFFF, 0.28), color(0xFFFFFF, 0)] as CFArray,
                                      locations: [0, 1])!,
                           startCenter: CGPoint(x: 400, y: 960), startRadius: 0,
                           endCenter: CGPoint(x: 400, y: 960), endRadius: 560, options: [])
    ctx.restoreGState()

    // Lens: ellipse with eccentricity e = c/a = 0.5, so b = a*sqrt(1 - e^2).
    let a: CGFloat = 335, e: CGFloat = 0.5
    let b = a * (1 - e * e).squareRoot()
    let c = a * e
    let centre = CGPoint(x: 512, y: 512)
    func ellipse(_ grow: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: centre.x - a - grow, y: centre.y - b - grow,
                                 width: 2 * (a + grow), height: 2 * (b + grow)), transform: nil)
    }

    // Rim
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x03123A, 0.55))
    ctx.addPath(ellipse(22)); ctx.setFillColor(color(0x0A2468)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(ellipse(22)); ctx.clip()
    ctx.drawLinearGradient(gradient([(0xEAF5FF, 0), (0x8CC4FF, 0.5), (0x2A67D8, 1)]),
                           start: CGPoint(x: 300, y: 800), end: CGPoint(x: 720, y: 220), options: [])
    ctx.restoreGState()

    // Glass
    ctx.saveGState()
    ctx.addPath(ellipse(0)); ctx.clip()
    ctx.drawRadialGradient(gradient([(0xBFE0FF, 0), (0x4C9BFF, 0.55), (0x1648B8, 1)]),
                           startCenter: CGPoint(x: centre.x + 40, y: centre.y + 40), startRadius: 0,
                           endCenter: centre, endRadius: a * 1.05, options: [.drawsAfterEndLocation])
    // Curved highlight along the upper-left
    let hl = CGMutablePath()
    hl.addEllipse(in: CGRect(x: centre.x - a * 0.92, y: centre.y - b * 0.05, width: a * 1.55, height: b * 1.15))
    ctx.addPath(hl); ctx.clip()
    ctx.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: [color(0xFFFFFF, 0.5), color(0xFFFFFF, 0)] as CFArray,
                                      locations: [0, 1])!,
                           start: CGPoint(x: centre.x - 120, y: centre.y + b), end: CGPoint(x: centre.x, y: centre.y - 20),
                           options: [])
    ctx.restoreGState()

    // Glow and star at the left focus
    let focus = CGPoint(x: centre.x - c, y: centre.y)
    ctx.saveGState()
    ctx.addPath(ellipse(0)); ctx.clip()
    ctx.drawRadialGradient(CGGradient(colorsSpace: rgb, colors: [color(0xFFFFFF, 0.85), color(0x9ED0FF, 0)] as CFArray,
                                      locations: [0, 1])!,
                           startCenter: focus, startRadius: 0, endCenter: focus, endRadius: 170, options: [])
    ctx.restoreGState()

    let starPath = star(center: focus, outer: 108, inner: 45)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 22, color: color(0xFFFFFF, 0.9))
    ctx.addPath(starPath); ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(starPath); ctx.clip()
    ctx.drawLinearGradient(gradient([(0xFFFFFF, 0), (0xCFE6FF, 1)]),
                           start: CGPoint(x: focus.x, y: focus.y + 108), end: CGPoint(x: focus.x, y: focus.y - 108), options: [])
    ctx.restoreGState()
    ctx.addPath(starPath); ctx.setLineJoin(.round); ctx.setLineWidth(3)
    ctx.setStrokeColor(color(0x3E86F0, 0.6)); ctx.strokePath()

    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to path: String) {
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    precondition(CGImageDestinationFinalize(dest), "could not write \(path)")
}

// usage: make-icon <output .iconset directory>
let outDir = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    writePNG(render(size: base), to: "\(outDir)/icon_\(base)x\(base).png")
    writePNG(render(size: base * 2), to: "\(outDir)/icon_\(base)x\(base)@2x.png")
}
