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

    private static var cachedScreenFrames: [CGRect]?
    private static var screenObserver: NSObjectProtocol?

    /// Where the arrow is now.
    static var current: CGPoint { arrow ?? NSEvent.mouseLocation }

    /// Every screen's frame, cached until display parameters change so hot mouse-move paths never
    /// bridge `NSScreen.screens` on every HID packet.
    static var screenFrames: [CGRect] {
        if let cachedScreenFrames { return cachedScreenFrames }
        observeScreenChanges()
        let frames = NSScreen.screens.map(\.frame)
        cachedScreenFrames = frames
        return frames
    }

    /// `point` in event coordinates (from the main display's top left) as a screen point.
    static func screenPoint(fromEvent point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: (screenFrames.first?.maxY ?? 0) - point.y)
    }

    /// `event`'s screen point without allocating an `NSEvent` wrapper.
    static func screenPoint(of event: CGEvent) -> CGPoint {
        screenPoint(fromEvent: event.location)
    }

    private static func observeScreenChanges() {
        guard screenObserver == nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { cachedScreenFrames = nil }
        }
    }
}
