import CoreGraphics

/// Which part of a display Smart zoom shows, in unit coordinates from the display's top left.
/// Either way the spot under the pointer stays under it, so a click lands on what it shows.
enum ZoomGeometry {
    /// The whole display, magnified `amount` times around the pointer at `pointer`.
    static func wholeScreen(pointer: CGPoint, amount: Double) -> CGRect {
        let size = 1 / amount
        return CGRect(x: pointer.x * (1 - size), y: pointer.y * (1 - size), width: size, height: size)
    }

    /// `rect` slid by `offset` but kept on the display, and the part of `offset` the display's edges stopped.
    static func slid(_ rect: CGRect, by offset: CGVector) -> (rect: CGRect, leftover: CGVector) {
        let x = min(max(rect.minX + offset.dx, 0), 1 - rect.width)
        let y = min(max(rect.minY + offset.dy, 0), 1 - rect.height)
        let leftover = CGVector(dx: offset.dx - (x - rect.minX), dy: offset.dy - (y - rect.minY))
        return (CGRect(x: x, y: y, width: rect.width, height: rect.height), leftover)
    }

    /// The spot of the display a zoom showing `shown` draws at `point`, both in units of the display.
    static func shownSpot(_ point: CGPoint, in shown: CGRect) -> CGPoint {
        CGPoint(x: shown.minX + point.x * shown.width, y: shown.minY + point.y * shown.height)
    }

    /// `point` moved inside `frame`, `margin` points from its edges.
    static func kept(_ point: CGPoint, inside frame: CGRect, margin: CGFloat) -> CGPoint {
        let inner = frame.insetBy(dx: margin, dy: margin)
        return CGPoint(x: min(max(point.x, inner.minX), inner.maxX), y: min(max(point.y, inner.minY), inner.maxY))
    }

    /// `rect` (points) with its edges moved to the nearest whole pixels at `scale` pixels per point,
    /// at least one pixel each way.
    static func pixelAligned(_ rect: CGRect, scale: CGFloat) -> CGRect {
        let minX = (rect.minX * scale).rounded(), minY = (rect.minY * scale).rounded()
        let maxX = max((rect.maxX * scale).rounded(), minX + 1), maxY = max((rect.maxY * scale).rounded(), minY + 1)
        return CGRect(x: minX / scale, y: minY / scale, width: (maxX - minX) / scale, height: (maxY - minY) / scale)
    }

    /// `rect` in Core Animation's unit space for a layer's contents, which starts at the bottom.
    static func layerRect(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
    }
}
