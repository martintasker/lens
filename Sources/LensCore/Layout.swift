import Foundation

/// Where an image of the given aspect ratio (width / height) lands when fitted
/// inside a view, preserving its shape. View coordinates, origin at the bottom
/// left (AppKit).
func fitRect(contentAspect: Double, viewWidth: Double, viewHeight: Double)
    -> (x: Double, y: Double, width: Double, height: Double) {
    guard contentAspect > 0, viewWidth > 0, viewHeight > 0 else { return (0, 0, viewWidth, viewHeight) }
    let viewAspect = viewWidth / viewHeight
    if contentAspect > viewAspect {
        let h = viewWidth / contentAspect
        return (0, (viewHeight - h) / 2, viewWidth, h)
    }
    let w = viewHeight * contentAspect
    return ((viewWidth - w) / 2, 0, w, viewHeight)
}

/// Maps a point in the reader's frame (normalised, y down) to view coordinates (y up).
///
/// `region` is the part of the *displayed* frame shown in the view (display orientation, see
/// `ViewRegion`). When `rotated180` is true the screen shows the reader's orientation directly;
/// otherwise it shows the raw camera image, which is the reader's frame turned through 180 degrees.
func viewPoint(forReaderPoint p: Point2, region: ViewRegion, viewWidth: Double, viewHeight: Double,
               rotated180: Bool) -> (x: Double, y: Double) {
    // Reader point in height units, then into display orientation.
    var d = Point2(p.x * region.aspect, p.y)
    if !rotated180 { d = Point2(region.aspect - d.x, 1 - d.y) }
    let rel = region.relative(d)
    let r = fitRect(contentAspect: region.regionAspect, viewWidth: viewWidth, viewHeight: viewHeight)
    return (r.x + rel.x * r.width, r.y + r.height - rel.y * r.height)
}
