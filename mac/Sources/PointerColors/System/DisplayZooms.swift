import AppKit

/// A zoom for each display, so each one zooms in and out by itself. A double tap, Esc or a laser
/// screenshot acts on the display under the pointer; the others keep their zoom until you go back
/// to them.
@MainActor
final class DisplayZooms {
    /// Makes a new display's zoom with the current settings.
    var make: () -> ScreenZoom = { ScreenZoom() }
    /// Called as a display zooms in, before anything shows.
    var onZoomIn: (() -> Void)?
    private var zooms: [CGDirectDisplayID: ScreenZoom] = [:]

    /// The zoom of the display under the pointer, made the first time it's needed.
    var underPointer: ScreenZoom? {
        let mouse = NSEvent.mouseLocation
        guard let id = NSScreen.screens.first(where: { $0.frame.contains(mouse) })?.displayID else { return nil }
        if let zoom = zooms[id] { return zoom }
        let zoom = make()
        zoom.onFinished = { [weak self] in self?.releaseIdleCaches() }
        zoom.onZoomIn = { [weak self] in self?.onZoomIn?() }
        zooms[id] = zoom
        return zoom
    }

    private func releaseIdleCaches() {
        guard !zooms.values.contains(where: \.isActive) else { return }
        SharpEnlarger.shared?.releaseCaches()
    }

    /// Whether the display under the pointer is zoomed in, without making it a zoom.
    var isZoomedUnderPointer: Bool {
        let mouse = NSEvent.mouseLocation
        guard let id = NSScreen.screens.first(where: { $0.frame.contains(mouse) })?.displayID else { return false }
        return zooms[id]?.isZoomed == true
    }

    /// Whether any display is zoomed in.
    var isZoomed: Bool { zooms.values.contains(where: \.isZoomed) }

    /// What the zoom on the display at `point` (global event coordinates) shows there, if it stays
    /// put and is zoomed in.
    func shownSpot(at point: CGPoint) -> CGPoint? {
        zooms.values.lazy.compactMap { $0.shownSpot(at: point) }.first
    }

    /// Applies a setting to every display's zoom made so far; later ones get it from `make`.
    func forEach(_ body: (ScreenZoom) -> Void) {
        zooms.values.forEach(body)
    }

    func zoomOutAll(animated: Bool = true) {
        forEach { $0.zoomOut(animated: animated) }
    }
}
