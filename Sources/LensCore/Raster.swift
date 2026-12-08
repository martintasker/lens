import Foundation

/// An 8-bit RGBA image in plain memory (row-major, top row first), the input to
/// page detection. Kept free of platform types so the detector is unit-testable.
struct RGBAImage {
    let width: Int
    let height: Int
    var pixels: [UInt8]   // 4 * width * height

    init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height * 4)
        self.width = width; self.height = height; self.pixels = pixels
    }

    init(width: Int, height: Int, fill: (UInt8, UInt8, UInt8)) {
        var p = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<width * height { p[i * 4] = fill.0; p[i * 4 + 1] = fill.1; p[i * 4 + 2] = fill.2 }
        self.init(width: width, height: height, pixels: p)
    }

    mutating func fillRect(x0: Int, y0: Int, x1: Int, y1: Int, color: (UInt8, UInt8, UInt8)) {
        for y in max(0, y0)..<min(height, y1) { for x in max(0, x0)..<min(width, x1) {
            let i = (y * width + x) * 4
            pixels[i] = color.0; pixels[i + 1] = color.1; pixels[i + 2] = color.2
        } }
    }

    /// Box-average downscale by an integer factor.
    func downscaled(by f: Int) -> RGBAImage {
        guard f > 1 else { return self }
        let w = width / f, h = height / f
        var out = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            var sum = (0, 0, 0)
            for dy in 0..<f { for dx in 0..<f {
                let i = ((y * f + dy) * width + x * f + dx) * 4
                sum.0 += Int(pixels[i]); sum.1 += Int(pixels[i + 1]); sum.2 += Int(pixels[i + 2])
            } }
            let n = f * f, o = (y * w + x) * 4
            out[o] = UInt8(sum.0 / n); out[o + 1] = UInt8(sum.1 / n); out[o + 2] = UInt8(sum.2 / n)
        } }
        return RGBAImage(width: w, height: h, pixels: out)
    }

    /// Rec. 601 luma, 0...255 per pixel.
    func luma() -> [Float] {
        var out = [Float](repeating: 0, count: width * height)
        for i in 0..<width * height {
            out[i] = 0.299 * Float(pixels[i * 4]) + 0.587 * Float(pixels[i * 4 + 1]) + 0.114 * Float(pixels[i * 4 + 2])
        }
        return out
    }
}

/// A binary raster (0 or 1 per cell) with the few morphological tools page
/// detection needs.
struct BinaryMask {
    let width: Int
    let height: Int
    var cells: [UInt8]

    init(width: Int, height: Int, cells: [UInt8]? = nil) {
        self.width = width; self.height = height
        self.cells = cells ?? [UInt8](repeating: 0, count: width * height)
    }

    subscript(x: Int, y: Int) -> UInt8 {
        get { cells[y * width + x] }
        set { cells[y * width + x] = newValue }
    }

    var count: Int { cells.reduce(0) { $0 + Int($1) } }

    /// Separable box max (dilation) or min (erosion) with the given radius.
    private func box(radius r: Int, takeMax: Bool) -> BinaryMask {
        var tmp = BinaryMask(width: width, height: height)
        for y in 0..<height { for x in 0..<width {
            var v: UInt8 = takeMax ? 0 : 1
            for dx in -r...r {
                let xx = x + dx
                // Outside the frame counts as background for dilation, foreground for erosion,
                // so that a page touching the frame edge is not eroded away from it.
                let s: UInt8 = (xx < 0 || xx >= width) ? (takeMax ? 0 : 1) : self[xx, y]
                v = takeMax ? max(v, s) : min(v, s)
            }
            tmp[x, y] = v
        } }
        var out = BinaryMask(width: width, height: height)
        for y in 0..<height { for x in 0..<width {
            var v: UInt8 = takeMax ? 0 : 1
            for dy in -r...r {
                let yy = y + dy
                let s: UInt8 = (yy < 0 || yy >= height) ? (takeMax ? 0 : 1) : tmp[x, yy]
                v = takeMax ? max(v, s) : min(v, s)
            }
            out[x, y] = v
        } }
        return out
    }

    func dilated(_ r: Int) -> BinaryMask { box(radius: r, takeMax: true) }
    func eroded(_ r: Int) -> BinaryMask { box(radius: r, takeMax: false) }
    func closed(_ r: Int) -> BinaryMask { dilated(r).eroded(r) }
    func opened(_ r: Int) -> BinaryMask { eroded(r).dilated(r) }

    /// The largest 4-connected component as its own mask, with its pixel count.
    func largestComponent() -> (mask: BinaryMask, area: Int) {
        var label = [Int32](repeating: 0, count: width * height)
        var best: (label: Int32, area: Int) = (0, 0)
        var next: Int32 = 1
        var stack: [Int] = []
        for start in 0..<width * height where cells[start] == 1 && label[start] == 0 {
            var area = 0
            stack.append(start); label[start] = next
            while let i = stack.popLast() {
                area += 1
                let x = i % width, y = i / width
                if x > 0, cells[i - 1] == 1, label[i - 1] == 0 { label[i - 1] = next; stack.append(i - 1) }
                if x < width - 1, cells[i + 1] == 1, label[i + 1] == 0 { label[i + 1] = next; stack.append(i + 1) }
                if y > 0, cells[i - width] == 1, label[i - width] == 0 { label[i - width] = next; stack.append(i - width) }
                if y < height - 1, cells[i + width] == 1, label[i + width] == 0 { label[i + width] = next; stack.append(i + width) }
            }
            if area > best.area { best = (next, area) }
            next += 1
        }
        var out = BinaryMask(width: width, height: height)
        if best.label != 0 { for i in 0..<width * height where label[i] == best.label { out.cells[i] = 1 } }
        return (out, best.area)
    }

    /// Outline points of the foreground (leftmost and rightmost cell of each row,
    /// topmost and bottommost of each column) in cell coordinates, for hulling.
    func extremePoints() -> [Point2] {
        var pts: [Point2] = []
        for y in 0..<height {
            if let l = (0..<width).first(where: { self[$0, y] == 1 }), let r = (0..<width).last(where: { self[$0, y] == 1 }) {
                pts.append(Point2(Double(l), Double(y))); pts.append(Point2(Double(r + 1), Double(y)))
            }
        }
        for x in 0..<width {
            if let t = (0..<height).first(where: { self[x, $0] == 1 }), let b = (0..<height).last(where: { self[x, $0] == 1 }) {
                pts.append(Point2(Double(x), Double(t))); pts.append(Point2(Double(x), Double(b + 1)))
            }
        }
        return pts
    }
}

extension BinaryMask {
    /// Fills background cells that are not connected to the border (holes inside the
    /// region, such as a coloured photo on a page).
    func filledHoles() -> BinaryMask {
        var outside = [UInt8](repeating: 0, count: width * height)
        var stack: [Int] = []
        func seed(_ i: Int) { if cells[i] == 0 && outside[i] == 0 { outside[i] = 1; stack.append(i) } }
        for x in 0..<width { seed(x); seed((height - 1) * width + x) }
        for y in 0..<height { seed(y * width); seed(y * width + width - 1) }
        while let i = stack.popLast() {
            let x = i % width, y = i / width
            if x > 0 { seed(i - 1) }
            if x < width - 1 { seed(i + 1) }
            if y > 0 { seed(i - width) }
            if y < height - 1 { seed(i + width) }
        }
        var out = self
        for i in 0..<width * height where cells[i] == 0 && outside[i] == 0 { out.cells[i] = 1 }
        return out
    }
}
