import Foundation

/// The direction text lines run at every point of a page, as a smooth field fitted to local
/// measurements. Lines on a curled page fan and bend; a low-order polynomial in position follows
/// that well enough, and tracing curves along the field gives lines that are straight on the flat page.
struct OrientationField {
    /// theta = c0 + c1 x + c2 y + c3 x^2 + c4 x y + c5 y^2 (radians, clockwise, y down), with
    /// x and y measured from `centre` in units of `scale`.
    var coefficients: [Double]
    var centre: Point2
    var scale: Double

    func theta(at p: Point2) -> Double {
        let x = (p.x - centre.x) / scale, y = (p.y - centre.y) / scale
        let c = coefficients
        return c[0] + c[1] * x + c[2] * y + c[3] * x * x + c[4] * x * y + c[5] * y * y
    }

    /// Unit direction of the text lines, and of "down the page" (normal to them), at p.
    func along(_ p: Point2) -> Point2 { let t = theta(at: p); return Point2(cos(t), sin(t)) }
    func down(_ p: Point2) -> Point2 { let t = theta(at: p); return Point2(-sin(t), cos(t)) }

    /// "Down the page" turned by `shear` from the normal to the lines. Under perspective the page's
    /// vertical edges are not perpendicular to its text lines in the picture; the shear is the difference.
    func down(_ p: Point2, shear: Double) -> Point2 {
        let t = theta(at: p) + shear + .pi / 2
        return Point2(cos(t), sin(t))
    }

    /// The shear implied by a straight vertical edge of the page (the gutter, from its top end to its
    /// bottom end): how far that edge is turned from the normal to the text lines. Limited to +/-25
    /// degrees, beyond which the measurement is more likely wrong than the page.
    func shear(edgeTop: Point2, edgeBottom: Point2) -> Double {
        let mid = Point2((edgeTop.x + edgeBottom.x) / 2, (edgeTop.y + edgeBottom.y) / 2)
        let edgeAngle = atan2(edgeBottom.y - edgeTop.y, edgeBottom.x - edgeTop.x)
        var d = edgeAngle - (theta(at: mid) + .pi / 2)
        while d > .pi { d -= 2 * .pi }
        while d < -.pi { d += 2 * .pi }
        let limit = 25.0 * .pi / 180
        return max(-limit, min(limit, d))
    }

    /// Fits the field from the ink inside a convex polygon (all in analysis pixels).
    /// Returns nil unless enough windows show clear text lines.
    static func fit(ink: [Point2], polygon: [Point2]) -> OrientationField? {
        let hull = convexHull(polygon)
        guard hull.count >= 3, ink.count >= 800 else { return nil }
        let xs = hull.map { $0.x }, ys = hull.map { $0.y }
        let x0 = xs.min()!, x1 = xs.max()!, y0 = ys.min()!, y1 = ys.max()!
        let w = x1 - x0, h = y1 - y0
        guard w > 40, h > 40 else { return nil }

        // Local angle in overlapping windows over the page.
        var samples: [(p: Point2, theta: Double, weight: Double)] = []
        let cols = 5, rows = 7
        let winW = w / 3, winH = h / 4.5
        for r in 0..<rows { for c in 0..<cols {
            let cx = x0 + w * (0.12 + 0.76 * Double(c) / Double(cols - 1))
            let cy = y0 + h * (0.10 + 0.80 * Double(r) / Double(rows - 1))
            let inWindow = ink.filter { abs($0.x - cx) <= winW / 2 && abs($0.y - cy) <= winH / 2 }
            guard inWindow.count >= 350, let est = PageAngle.textAngle(ink: inWindow, maxDegrees: 40),
                  est.confidence >= 0.35 else { continue }
            samples.append((Point2(cx, cy), est.degrees * .pi / 180, est.confidence))
        } }
        guard samples.count >= 8 else { return nil }

        let centre = Point2((x0 + x1) / 2, (y0 + y1) / 2), scale = max(w, h) / 2
        func basis(_ p: Point2) -> [Double] {
            let x = (p.x - centre.x) / scale, y = (p.y - centre.y) / scale
            return [1, x, y, x * x, x * y, y * y]
        }
        // Weighted least squares, then once more with outliers (spurious windows) down-weighted.
        var weights = samples.map { $0.weight }
        var coeffs = [Double](repeating: 0, count: 6)
        for pass in 0..<2 {
            guard let c = solveWeighted(samples.map { basis($0.p) }, samples.map { $0.theta }, weights) else { return nil }
            coeffs = c
            if pass == 0 {
                for i in samples.indices {
                    let predicted = zip(coeffs, basis(samples[i].p)).map { $0 * $1 }.reduce(0, +)
                    let err = abs(predicted - samples[i].theta) * 180 / .pi
                    weights[i] = samples[i].weight * (err > 4 ? 0.05 : 1)
                }
            }
        }
        return OrientationField(coefficients: coeffs, centre: centre, scale: scale)
    }

    /// Solves the weighted normal equations by Gaussian elimination (6 unknowns, with a little
    /// ridge so a poorly spread set of windows cannot make the curvature terms explode).
    private static func solveWeighted(_ rows: [[Double]], _ y: [Double], _ w: [Double]) -> [Double]? {
        let n = 6
        var a = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n)
        for k in rows.indices {
            for i in 0..<n {
                for j in 0..<n { a[i][j] += w[k] * rows[k][i] * rows[k][j] }
                a[i][n] += w[k] * rows[k][i] * y[k]
            }
        }
        for i in 3..<n { a[i][i] += 0.15 }     // damp the quadratic terms
        for i in 0..<n {
            var pivot = i
            for r in (i + 1)..<n where abs(a[r][i]) > abs(a[pivot][i]) { pivot = r }
            guard abs(a[pivot][i]) > 1e-12 else { return nil }
            a.swapAt(i, pivot)
            for r in 0..<n where r != i {
                let f = a[r][i] / a[i][i]
                for c in i...n { a[r][c] -= f * a[i][c] }
            }
        }
        return (0..<n).map { a[$0][n] / a[$0][$0] }
    }
}

extension DewarpBuilder {
    /// Fits y = a + b j to the values (j = 0, 1, ...): weighted least squares that trusts the middle
    /// rows most, then drops rows far from the first fit and fits again.
    static func robustLine(_ values: [Double]) -> (a: Double, b: Double)? {
        let n = values.count
        guard n >= 4 else { return nil }
        var weights = (0..<n).map { j -> Double in
            let t = Double(j) / Double(n - 1)
            return (t < 0.12 || t > 0.88) ? 0.2 : 1
        }
        var fit = (a: 0.0, b: 0.0)
        for pass in 0..<2 {
            var sw = 0.0, sj = 0.0, sy = 0.0, sjj = 0.0, sjy = 0.0
            for j in 0..<n { let w = weights[j], x = Double(j); sw += w; sj += w * x; sy += w * values[j]; sjj += w * x * x; sjy += w * x * values[j] }
            let det = sw * sjj - sj * sj
            guard det > 1e-9 else { return nil }
            fit = (a: (sy * sjj - sj * sjy) / det, b: (sw * sjy - sj * sy) / det)
            if pass == 0 {
                let typical = values.sorted()[n / 2]
                for j in 0..<n where abs(values[j] - (fit.a + fit.b * Double(j))) > 0.12 * typical { weights[j] *= 0.05 }
            }
        }
        return fit
    }

    /// Builds the flattening mesh by following the text-line field: a column is traced up and down
    /// the page from its middle along the "down" direction, then from points along it, rows are traced
    /// both ways along the line direction, until each leaves the page. Every row therefore follows a text line, so lines come
    /// out straight and parallel however the page curls.
    ///
    /// - Parameters:
    ///   - polygon: the page outline in analysis pixels (its convex hull is used).
    ///   - unit: pixels per frame-height unit.
    static func mesh(field: OrientationField, polygon: [Point2], unit: Double, shear: Double = 0,
                     columns nx: Int = defaultColumns, rows ny: Int = defaultRows) -> DewarpMesh? {
        let hull = convexHull(polygon)
        guard hull.count >= 3 else { return nil }
        let c = Point2(hull.map { $0.x }.reduce(0, +) / Double(hull.count), hull.map { $0.y }.reduce(0, +) / Double(hull.count))
        // Stay a little inside the outline: its edges are shadowed, and often cut by the frame.
        let inner = hull.map { c + ($0 - c) * 0.97 }
        func inside(_ p: Point2) -> Bool { PageDetector.pointInConvex(p, inner) }

        let ys = inner.map { $0.y }, xs = inner.map { $0.x }
        // Seed: the middle of the page. (Tracing from the edge would drift straight out of the outline.)
        let s0 = Point2((xs.min()! + xs.max()!) / 2, (ys.min()! + ys.max()!) / 2)
        guard inside(s0) else { return nil }

        let step = 2.0
        func trace(from start: Point2, _ dir: (Point2) -> Point2, sign: Double) -> [Point2] {
            var pts = [start], p = start
            for _ in 0..<1500 {
                let d1 = dir(p)
                let mid = Point2(p.x + sign * 0.5 * step * d1.x, p.y + sign * 0.5 * step * d1.y)
                let d2 = dir(mid)
                let next = Point2(p.x + sign * step * d2.x, p.y + sign * step * d2.y)
                guard inside(next) else { break }
                pts.append(next); p = next
            }
            return pts
        }

        let downField: (Point2) -> Point2 = { field.down($0, shear: shear) }
        let upward = trace(from: s0, downField, sign: -1)
        let downward = trace(from: s0, downField, sign: 1)
        let column = Chain(Array(upward.reversed()) + downward.dropFirst())
        guard column.length > 60 else { return nil }

        // How far each row runs to either side before leaving the page. Under perspective the page
        // narrows away from the camera, so these lengths change smoothly down the page; fitting a line
        // through them (ignoring the rows near the top and bottom, which a tilted outline cuts short)
        // makes the flat page a rectangle with its edges straight and the text size even.
        let starts = (0...ny).map { column.point(at: Double($0) / Double(ny)) }
        var leftLengths: [Double] = [], rightLengths: [Double] = []
        for start in starts {
            leftLengths.append(Chain(trace(from: start, field.along, sign: -1)).length)
            rightLengths.append(Chain(trace(from: start, field.along, sign: 1)).length)
        }
        guard let leftFit = robustLine(leftLengths), let rightFit = robustLine(rightLengths) else { return nil }
        let leftOf = { (j: Int) in max(8.0, leftFit.a + leftFit.b * Double(j)) }
        let rightOf = { (j: Int) in max(8.0, rightFit.a + rightFit.b * Double(j)) }
        let meanWidth = (0...ny).map { leftOf($0) + rightOf($0) }.reduce(0, +) / Double(ny + 1)
        guard meanWidth > 60 else { return nil }

        func traceLength(from start: Point2, sign: Double, length: Double) -> [Point2] {
            var pts = [start], p = start, travelled = 0.0
            while travelled < length {
                let h = min(step, length - travelled)
                let d1 = field.along(p)
                let mid = Point2(p.x + sign * 0.5 * h * d1.x, p.y + sign * 0.5 * h * d1.y)
                let d2 = field.along(mid)
                p = Point2(p.x + sign * h * d2.x, p.y + sign * h * d2.y)
                pts.append(p); travelled += h
            }
            return pts
        }

        var gridPoints: [Point2] = []
        for (j, start) in starts.enumerated() {
            let row = Array(traceLength(from: start, sign: -1, length: leftOf(j)).reversed())
                + traceLength(from: start, sign: 1, length: rightOf(j)).dropFirst()
            let chain = Chain(row)
            for i in 0...nx { gridPoints.append(chain.point(at: Double(i) / Double(nx))) }
        }

        let pts = gridPoints.map { Point2($0.x / unit, $0.y / unit) }
        return DewarpMesh(nx: nx, ny: ny, points: pts, flatWidth: meanWidth / unit, flatHeight: column.length / unit)
    }
}
