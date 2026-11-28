import AppKit

/// Where macOS draws the arrow, in screen coordinates like `NSEvent.mouseLocation`.
///
/// While a zoom that stays put sends events on to what it shows under the arrow, macOS reports the
/// pointer at that spot too (`NSEvent.mouseLocation` follows the events; measured), while the arrow
/// stays where the mouse put it. What's drawn by the arrow, like the ring, the pulses and the laser,
/// asks here instead.
@MainActor
enum PointerSpot {
    /// The arrow's spot as the last event the zoom sent on came; nil once events go where they are.
    static var arrow: CGPoint?

    /// Where the arrow is now.
    static var current: CGPoint { arrow ?? NSEvent.mouseLocation }

    /// `point` in event coordinates (from the main display's top left) as a screen point.
    static func screenPoint(fromEvent point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }
}
