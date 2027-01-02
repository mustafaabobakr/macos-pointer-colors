import QuartzCore

/// A mask that leaves everything visible except a tiny square under the pointer.
///
/// Shottr and CleanShot pick the window to capture by the topmost window with a drawn pixel right
/// under the pointer. A ring, pulse or laser dot there, even a faint one, made them pick the
/// overlay's full-display window instead of the window below. The hole sits under the pointer's
/// hotspot, so the cursor covers it. It's built from four plain layers around the hole, so following
/// the pointer only moves them and never redraws a full-display picture.
@MainActor
final class PointerHoleMask: CALayer {
    /// The hole's side, in points: one pixel on a 1x display. Screenshots leave the pointer out, so a larger hole shows in them.
    static let side = 1.0

    private let parts = (0..<4).map { _ in CALayer() }
    private var lastBounds: CGRect?
    private var lastHole: CGRect = .null

    override init() {
        super.init()
        for part in parts {
            part.backgroundColor = CGColor(gray: 0, alpha: 1)
            addSublayer(part)
        }
    }

    override init(layer: Any) { super.init(layer: layer) }

    required init?(coder: NSCoder) { nil }

    /// Covers `bounds`, with the hole at `point` (in the same coordinates). With `point` nil or
    /// off `bounds`, as when the pointer is on another display, there's no hole. Returns true when
    /// any layer frame actually changed.
    @discardableResult
    func place(hole point: CGPoint?, in bounds: CGRect) -> Bool {
        let local = CGRect(origin: .zero, size: bounds.size)
        let rawHole = point.map { Self.square(around: CGPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY)) } ?? .null
        let effectiveHole = !rawHole.isNull && local.intersects(rawHole) ? rawHole : .null
        guard lastBounds != bounds || lastHole != effectiveHole else { return false }
        lastBounds = bounds
        lastHole = effectiveHole
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = bounds
        if effectiveHole.isNull {
            parts[0].frame = local
            parts[1].frame = .zero
            parts[2].frame = .zero
            parts[3].frame = .zero
        } else {
            parts[0].frame = CGRect(x: local.minX, y: local.minY, width: local.width, height: max(effectiveHole.minY - local.minY, 0))
            parts[1].frame = CGRect(x: local.minX, y: effectiveHole.maxY, width: local.width, height: max(local.maxY - effectiveHole.maxY, 0))
            parts[2].frame = CGRect(x: local.minX, y: effectiveHole.minY, width: max(effectiveHole.minX - local.minX, 0), height: effectiveHole.height)
            parts[3].frame = CGRect(x: effectiveHole.maxX, y: effectiveHole.minY, width: max(local.maxX - effectiveHole.maxX, 0), height: effectiveHole.height)
        }
        CATransaction.commit()
        return true
    }

    /// The hole for a pointer at `point`: the whole point the pointer is in. The pointer is often partway through one, and pieces that
    /// meet partway through a pixel each cover only part of it, which showed as a dark line across every effect. Rows are counted
    /// from the top of the display and `point` from the bottom, so a whole `y` is the top of its row.
    private static func square(around point: CGPoint) -> CGRect {
        CGRect(x: point.x.rounded(.down), y: point.y.rounded(.up) - side, width: side, height: side)
    }

    /// Below, above, left of and right of `hole`, together covering `bounds` but the hole.
    static func pieces(of bounds: CGRect, around hole: CGRect) -> [CGRect] {
        guard !hole.isNull, bounds.intersects(hole) else { return [bounds, .zero, .zero, .zero] }
        let below = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(hole.minY - bounds.minY, 0))
        let above = CGRect(x: bounds.minX, y: hole.maxY, width: bounds.width, height: max(bounds.maxY - hole.maxY, 0))
        let left = CGRect(x: bounds.minX, y: hole.minY, width: max(hole.minX - bounds.minX, 0), height: hole.height)
        let right = CGRect(x: hole.maxX, y: hole.minY, width: max(bounds.maxX - hole.maxX, 0), height: hole.height)
        return [below, above, left, right]
    }
}
