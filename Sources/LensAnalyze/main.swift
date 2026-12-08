import CoreGraphics
import Foundation
import ImageIO

// Offline analysis tool: runs the page analysis on still images and writes
// overlay PNGs for inspection.  usage: lens-analyze <outdir> <image.png>...
func writePNG(_ image: CGImage, to path: String) {
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

func drawQuad(_ q: Quad, in ctx: CGContext, w: Int, h: Int, color: CGColor) {
    ctx.setStrokeColor(color); ctx.setLineWidth(3)
    for i in 0..<5 {
        let p = q.corners[i % 4]
        let pt = CGPoint(x: p.x * Double(w), y: Double(h) - p.y * Double(h))
        i == 0 ? ctx.move(to: pt) : ctx.addLine(to: pt)
    }
    ctx.strokePath()
}

/// Tiles the images into a grid (4 columns) so many results can be judged at once.
func contactSheet(_ images: [CGImage], cell: CGSize) -> CGImage? {
    let cols = 4, rows = (images.count + cols - 1) / cols
    guard let ctx = CGContext(data: nil, width: Int(cell.width) * cols, height: Int(cell.height) * rows,
                              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    for (i, img) in images.enumerated() {
        let x = CGFloat(i % cols) * cell.width, y = CGFloat(rows - 1 - i / cols) * cell.height
        ctx.draw(img, in: CGRect(x: x + 1, y: y + 1, width: cell.width - 2, height: cell.height - 2))
    }
    return ctx.makeImage()
}

let args = CommandLine.arguments
var results: [CGImage] = []
let outDir = args[1]
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
for path in args.dropFirst(2) {
    guard let frame = AnalysisFrame.load(path: path) else { print("cannot load \(path)"); continue }
    let name = (path as NSString).lastPathComponent
    guard let ctx = CGContext(data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
    ctx.draw(frame.image, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
    // Tint paper-like pixels green to judge the mask.
    let mask = PageDetector.paperMask(frame.rgba)
    if let data = ctx.data?.assumingMemoryBound(to: UInt8.self) {
        for y in 0..<frame.height { for x in 0..<frame.width where mask[x, y] == 1 {
            // Bitmap context memory is top row first.
            let i = (y * frame.width + x) * 4
            data[i] = data[i] / 2; data[i + 1] = UInt8(min(255, Int(data[i + 1]) / 2 + 110)); data[i + 2] = data[i + 2] / 2
        } }
    }
    if let r = PageDetector.detectSpread(frame.rgba) {
        drawQuad(r.spread, in: ctx, w: frame.width, h: frame.height, color: CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        drawQuad(Quad(r.hull[0], r.hull[0], r.hull[0], r.hull[0]), in: ctx, w: frame.width, h: frame.height, color: .black)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 0, alpha: 1)); ctx.setLineWidth(1.5)
        for (i, p) in (r.hull + [r.hull[0]]).enumerated() {
            let pt = CGPoint(x: p.x * Double(frame.width), y: Double(frame.height) - p.y * Double(frame.height))
            i == 0 ? ctx.move(to: pt) : ctx.addLine(to: pt)
        }
        ctx.strokePath()
        if let g = r.gutter, let l = r.left, let rr = r.right {
            drawQuad(l, in: ctx, w: frame.width, h: frame.height, color: CGColor(red: 0, green: 0.4, blue: 1, alpha: 1))
            drawQuad(rr, in: ctx, w: frame.width, h: frame.height, color: CGColor(red: 1, green: 0, blue: 1, alpha: 1))
            drawQuad(Quad(g.top, g.bottom, g.bottom, g.top), in: ctx, w: frame.width, h: frame.height, color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            print("\(name): focus L \(String(format: "%.2f", r.focusLeft ?? -1)) R \(String(format: "%.2f", r.focusRight ?? -1))")
            print("\(name): gutter strength \(String(format: "%.3f", g.strength))")
        } else { print("\(name): no gutter") }
        func fmt(_ a: AngleEstimate?) -> String { a.map { String(format: "%+.1f (c %.2f)", $0.degrees, $0.confidence) } ?? "-" }
        let e = PageAngle.edgeAngle(r.spread, aspect: r.aspect)
        print("\(name): edge angle \(String(format: "%+.1f (c %.2f)", e.degrees, e.confidence))")
        print("\(name): angle spread \(fmt(r.angleSpread))  left \(fmt(r.angleLeft))  right \(fmt(r.angleRight))")
        if let m = r.maps {
            var onPage = 0, photo = 0
            for i in 0..<AnalysisMaps.width * AnalysisMaps.height where m.rgba[i * 4] > 128 {
                onPage += 1; if m.rgba[i * 4 + 2] > 128 { photo += 1 }
            }
            print("\(name): photo-like \(String(format: "%.1f", 100 * Double(photo) / Double(max(1, onPage))))% of page")
        }
        print("\(name): area \(String(format: "%.2f", r.areaFraction)) conf \(String(format: "%.2f", r.confidence))")
    } else { print("\(name): no page") }
    print("\(name): mask covers \(String(format: "%.2f", Double(mask.count) / Double(frame.width * frame.height)))")
    let out = ctx.makeImage()!
    results.append(out)
    writePNG(out, to: "\(outDir)/\(name)")
}
if let sheet = contactSheet(results, cell: CGSize(width: 480, height: 270)) {
    writePNG(sheet, to: "\(outDir)/sheet.png")
}
