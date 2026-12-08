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
/// `region` is the part of the *displayed* image shown in the view, in display
/// coordinates, and `contentAspect` is the whole frame's width / height. When
/// `rotated180` is true the screen shows the reader's orientation directly;
/// otherwise it shows the raw camera image, which is the reader's frame turned
/// through 180 degrees.
func viewPoint(forReaderPoint p: Point2, region: Region = .full, contentAspect: Double,
               viewWidth: Double, viewHeight: Double, rotated180: Bool) -> (x: Double, y: Double) {
    let dx = rotated180 ? p.x : 1 - p.x
    let dy = rotated180 ? p.y : 1 - p.y
    let regionAspect = contentAspect * region.width / region.height
    let r = fitRect(contentAspect: regionAspect, viewWidth: viewWidth, viewHeight: viewHeight)
    let u = (dx - region.minX) / region.width
    let v = (dy - region.minY) / region.height
    return (r.x + u * r.width, r.y + r.height - v * r.height)
}
