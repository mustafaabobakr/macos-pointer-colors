import AppKit
import Observation

/// Shows the ring, pulse and laser in one transparent window per display.
///
/// The windows cover whole displays so a laser trail can go anywhere, ignore the mouse so clicks
/// pass straight through, and show on every Space and over full-screen apps. They exist only while
/// something is switched on, and the mouse is only watched then. They're on screen only while
/// something is drawn or fading: a screenshot app that captures the window under the pointer
/// would otherwise find one of them on top of every window and offer the whole display. Everything in them is a Core
/// Animation layer that the app moves or hands an animation to, so nothing is redrawn per frame.
///
/// With Block clicks on, a laser drag with its keys held goes through the session event tap when Accessibility allows it:
/// the tap sees the press before any app and drops it, so even a game that reads the mouse on its own
/// can't take the drag. Without the tap, the windows catch the mouse instead.
@MainActor
final class HighlightOverlay {
    private let settings: PointerHighlight
    private let pair: () -> PointerPair
    private let pointerScale: () -> Double
    private let tap: MouseEventTap
    private var style = HighlightStyle()
    private(set) var windows: [NSPanel] = []
    /// The displays the windows were made for.
    private var builtLayout: ScreenLayout?
    /// The windows are on screen; they're ordered out while nothing is drawn.
    private var windowsShown = false { didSet { if windowsShown != oldValue { watchMoves() } } }
    /// When something was last drawn, so the windows stay until it has faded.
    private var lastDrawn: TimeInterval = 0
    /// Each display's layers, with the display's frame in global coordinates.
    private var displays: [DisplayLayers] = []
    private var monitors: [Any] = []
    /// Hear plain moves, which come by the hundred, only while one matters.
    private var moveMonitors: [Any] = []
    private var lostReleaseTimer: Timer?
    /// The windows are catching the mouse so a drag with the laser's keys held draws instead of reaching the app below.
    private var isCapturing = false { didSet { if isCapturing != oldValue { watchMoves() } } }
    /// The tap took the press that started this laser drag, so it also takes the drag and the release.
    private var tapOwnsDrag = false
    private var isWatchingTap = false
    /// The tap moves what follows the pointer as soon as it sees a move.
    private var isFollowingTap = false
    /// Moves wait until the ring has followed.
    private var followsBeforeApps = false
    /// The points the current trail has passed through, for a screenshot of it; nil between trails.
    private var trailBounds: CGRect?
    /// Counts trails, so a screenshot that kept its trail on screen only fades that one.
    private var trailNumber = 0
    /// A screenshot with the trail in it is being taken, so the trail stays until it's done. The
    /// hole under the pointer closes meanwhile, so the picture shows the trail whole.
    private var isHoldingTrail = false { didSet { placeHole(at: PointerSpot.current) } }
    /// Whether something that zooms should hold still for the laser: its keys are held, or a
    /// drawing is under way or waiting for its screenshot. Called with repeats; it must not mind.
    var onHold: (Bool) -> Void = { _ in }
    /// A laser screenshot is done, after the zoom is let go, with what it asked for.
    var onShotTaken: (LaserShot) -> Void = { _ in }
    /// The global area the Magic Mouse zoom shows on screen; nil when nothing is zoomed.
    var zoomedArea: () -> CGRect? = { nil }
    private var isDrawing = false { didSet { reportHold() } }
    /// The laser's keys are held, so a drag would draw.
    private var keysArmLaser = false {
        didSet {
            reportHold()
            if keysArmLaser != oldValue { watchMoves() }
        }
    }

    /// Everything but plain moves, which `watchMoves` sees to.
    private static let events: NSEvent.EventTypeMask = [.leftMouseDragged, .rightMouseDragged,
                                                        .otherMouseDragged, .leftMouseDown, .rightMouseDown,
                                                        .otherMouseDown, .leftMouseUp, .rightMouseUp,
                                                        .otherMouseUp, .flagsChanged]

    init(settings: PointerHighlight, pair: @escaping () -> PointerPair, pointerScale: @escaping () -> Double) {
        self.settings = settings
        self.pair = pair
        self.pointerScale = pointerScale
        tap = .shared
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenParametersChanged() }
        }
        DispatchQueue.main.async { [weak self] in self?.observeAndUpdate() }
    }

    /// Shows the current pair, size and settings.
    func refresh() {
        style = HighlightStyle(settings: settings, pair: pair(), pointerScale: pointerScale())
        placeRing(at: PointerSpot.current)
        placeHole(at: PointerSpot.current)
        displays.forEach { $0.laser.restyleStroke(style) }
    }

    // MARK: On and off

    /// Runs `update` inside `withObservationTracking` so `HighlightStyle` is built once per change
    /// instead of once to register tracking and a second time inside `refresh()`.
    private func observeAndUpdate() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                self?.observeAndUpdate()
            }
        }
    }

    private func update() {
        refresh()
        if settings.isActive { start() } else { stop() }
        watchTap()
        watchFollow()
        watchMoves()
    }

    /// While anything is on, the tap moves the ring, the long-press ring and the hole under the
    /// pointer before any app gets the move. A screenshot app that picks the window under the pointer
    /// as each move arrives would otherwise still find the ring where the pointer was a moment
    /// before, around where it is now. Without Accessibility only the event monitor moves them.
    private func watchFollow() {
        // Only a ring that stays by the pointer must be in place before the apps get the move; anything else follows alongside.
        let needsEarly = settings.isActive && settings.showsRing
        guard settings.isActive != isFollowingTap || needsEarly != followsBeforeApps else { return }
        isFollowingTap = settings.isActive
        followsBeforeApps = needsEarly
        tap.set(Self.followID, types: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged],
                role: followsBeforeApps ? .answers : .watches, handler: isFollowingTap ? { [weak self] type, event in
                    self?.followEarly(type, event)
                    return .pass
                } : nil)
    }

    private static let followID = "highlightFollow"

    /// Hears plain moves only while one can change something. Nothing is drawn most of the time, and waking the app for every
    /// move then was nearly all the highlight cost.
    private func watchMoves() {
        // The tap's hook only moves what the windows show.
        tap.pause(Self.followID, !windowsShown)
        let keysMatter = settings.laserNeedsKeys && settings.laserDraws(keysHeld: true)
        let needed = Self.needsMoves(isActive: settings.isActive, isShowing: windowsShown,
                                     followsAlways: settings.showsRing || settings.laserDotShows(drawing: false),
                                     keysAreHeld: keysArmLaser || isCapturing, mustLookForKeys: keysMatter && !tap.isTrusted)
        guard needed == moveMonitors.isEmpty else { return }
        moveMonitors.forEach(NSEvent.removeMonitor)
        moveMonitors = needed ? monitors(for: .mouseMoved) : []
    }

    /// Something is drawn, or the ring or the laser's dot follows the pointer all the time, or the laser's keys are down, so that a
    /// release that went unseen shows at the next move. `mustLookForKeys`: macOS may tell only an app with Accessibility about keys
    /// pressed in others, so without it each move looks whether the laser's are held.
    nonisolated static func needsMoves(isActive: Bool, isShowing: Bool, followsAlways: Bool, keysAreHeld: Bool, mustLookForKeys: Bool) -> Bool {
        isActive && (isShowing || followsAlways || keysAreHeld || mustLookForKeys)
    }

    /// Where the arrow is on screen for `event`. A zoom that stays put sends events on to what it shows
    /// under the arrow, so what's drawn on screen reads the event as it came.
    private func screenPoint(of event: CGEvent) -> CGPoint {
        PointerSpot.screenPoint(of: tap.unmoved ?? event)
    }

    /// Moves what follows the pointer and sends it to the screen at once, before the tap lets the move go on.
    private func followEarly(_ type: CGEventType, _ event: CGEvent) {
        guard windowsShown, !displays.isEmpty else { return }
        let point = screenPoint(of: event)
        var changed = placeRing(at: point)
        changed = placeHole(at: point) || changed
        for display in displays where display.pulses.moveHold(to: local(point, in: display.frame)) {
            changed = true
        }
        if type == .mouseMoved { changed = moveDot(to: point, drawing: false) || changed }
        if changed { CATransaction.flush() }
    }

    /// Hooks into the tap while a laser drag keeps its clicks. Setting a handler rebuilds the tap, so only on a change.
    private func watchTap() {
        guard blocksClicks != isWatchingTap else { return }
        isWatchingTap = blocksClicks
        tapOwnsDrag = false
        tap.set(Self.tapID, types: [.leftMouseDown, .leftMouseDragged, .leftMouseUp],
                handler: isWatchingTap ? { [weak self] in self?.tapEvent($0, $1) ?? .pass } : nil)
    }

    /// The laser draws only while its keys are held, and that drag mustn't reach the app: the one case
    /// where the overlay takes the mouse. With Block clicks off, the drag draws and reaches the app too.
    private var blocksClicks: Bool {
        settings.laserOn && settings.laserTrail && settings.laserNeedsKeys && settings.laserBlocksClicks
    }

    private static let tapID = "highlightLaser"

    private func start() {
        if windows.isEmpty { rebuildWindows() }
        if settings.showsRing { showWindows() }
        syncIdleTimer()
        guard monitors.isEmpty else { return }
        monitors = monitors(for: Self.events)
    }

    /// Hands events over other apps, and over this app's own windows, to `handle`.
    private func monitors(for events: NSEvent.EventTypeMask) -> [Any] {
        let global = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event.type) }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event.type) }
            return event
        }
        return [global, local].compactMap { $0 }
    }

    private var needsIdleTimer: Bool {
        if tapOwnsDrag || isDrawing || displays.contains(where: { $0.pulses.hasActiveHold }) { return true }
        return windowsShown && !settings.showsRing
    }

    private func syncIdleTimer() {
        if needsIdleTimer {
            guard lostReleaseTimer == nil else { return }
            lostReleaseTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.endLostPress()
                    self?.hideWindowsWhenIdle()
                    self?.syncIdleTimer()
                }
            }
        } else {
            lostReleaseTimer?.invalidate()
            lostReleaseTimer = nil
        }
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        lostReleaseTimer?.invalidate()
        lostReleaseTimer = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
        windowsShown = false
        displays = []
    }

    /// Makes the windows again only for a display that was added, removed, moved or resized, or when
    /// macOS moved a window off its display. Rebuilding on every step of a brightness fade froze the mouse for a second.
    private func screenParametersChanged() {
        let layout = ScreenLayout.current
        let windowsFit = windows.isEmpty || windows.map(\.frame) == layout.screens.map(\.frame)
        guard layout != builtLayout || !windowsFit else { return }
        rebuildWindows()
    }

    private func rebuildWindows() {
        builtLayout = .current
        windows.forEach { $0.orderOut(nil) }
        windowsShown = false
        displays = []
        windows = settings.isActive ? NSScreen.screens.map(makeWindow) : []
        placeRing(at: PointerSpot.current)
        placeHole(at: PointerSpot.current)
    }

    /// Puts the windows on screen before something is drawn in them, and notes when.
    private func showWindows() {
        lastDrawn = ProcessInfo.processInfo.systemUptime
        guard !windowsShown else { return }
        windowsShown = true
        let point = PointerSpot.current
        placeRing(at: point)
        placeHole(at: point)
        windows.forEach { $0.orderFrontRegardless() }
        syncIdleTimer()
    }

    /// Takes the windows off screen once nothing is drawn and the last drawing has faded.
    private func hideWindowsWhenIdle() {
        guard windowsShown, !settings.showsRing, !isDrawing, !isHoldingTrail, !isCapturing,
              !tapOwnsDrag, NSEvent.pressedMouseButtons == 0 else { return }
        guard ProcessInfo.processInfo.systemUptime - lastDrawn > fadeTime else { return }
        windowsShown = false
        windows.forEach { $0.orderOut(nil) }
        syncIdleTimer()
    }

    /// Seconds the longest effect takes to fade after it was last drawn, with a little to spare.
    private var fadeTime: Double {
        max(style.pulseDuration, style.trailFade, style.dotFade, Hold.release) + 0.5
    }

    /// The event may draw something: a pulse or laser trail on a click, the dot on a move. The
    /// laser's keys alone draw nothing, so holding them (as part of a screenshot shortcut, say)
    /// doesn't bring the windows up, unless the windows have to catch the drag.
    private func mayDraw(_ type: NSEvent.EventType) -> Bool {
        if settings.showsRing || isCapturing || isDrawing { return true }
        if Self.buttonTypes.contains(type) { return true }
        return settings.laserDotShows(drawing: false)
    }

    private static let buttonTypes: Set<NSEvent.EventType> = [.leftMouseDown, .rightMouseDown, .otherMouseDown,
                                                               .leftMouseUp, .rightMouseUp, .otherMouseUp]

    private func makeWindow(for screen: NSScreen) -> NSPanel {
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        let container = NSView(frame: bounds)
        let layers = DisplayLayers(frame: screen.frame, effects: NSView(frame: bounds), hole: PointerHoleMask(),
                                   ring: RingLayerView(frame: bounds), laser: LaserLayerView(frame: bounds),
                                   pulses: PulseLayerView(frame: bounds))
        // The ring, laser and pulses sit in one view masked by the hole under the pointer.
        layers.effects.wantsLayer = true
        layers.effects.layer?.mask = layers.hole
        for (view, parent) in [(layers.effects, container), (layers.ring, layers.effects),
                               (layers.laser, layers.effects), (layers.pulses, layers.effects)] as [(NSView, NSView)] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            parent.addSubview(view)
        }
        displays.append(layers)
        panel.contentView = container
        panel.setFrame(screen.frame, display: false)
        return panel
    }

    // MARK: Events

    private func handle(_ type: NSEvent.EventType) {
        if tapOwnsDrag, Self.leftButtonTypes.contains(type) { return }
        let point = PointerSpot.current
        let keysHeld = settings.laserKeysHeld(in: NSEvent.modifierFlags)
        updateCapture(keysHeld: keysHeld)
        keysArmLaser = keysHeld && settings.laserNeedsKeys && settings.laserDraws(keysHeld: true)
        if mayDraw(type) { showWindows() }
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            press(at: point, isLeft: type == .leftMouseDown, keysHeld: keysHeld)
        case .leftMouseDragged:
            let draws = settings.laserDraws(keysHeld: keysHeld)
            follow(point, drawing: draws)
            if draws { extendTrail(to: point) }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            release(at: point)
        case .mouseMoved, .rightMouseDragged, .otherMouseDragged:
            // When the event tap is active, `followEarly` already moved the ring, hole, hold and dot.
            guard !(isFollowingTap && tap.isRunning && windowsShown) else { break }
            follow(point, drawing: false)
        default:
            follow(point, drawing: false)
        }
    }

    private static let leftButtonTypes: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]

    /// A click sends out a pulse, and starts a laser trail with the left button; both when both are on.
    private func press(at point: CGPoint, isLeft: Bool, keysHeld: Bool) {
        pressPulse(at: point, isLeft: isLeft)
        if isLeft, settings.laserDraws(keysHeld: keysHeld) { startTrail(at: point) }
        syncIdleTimer()
    }

    /// The button came up: the trail fades and, after a long press, a pulse goes out.
    private func release(at point: CGPoint) {
        releasePulse(at: point)
        if let shot = finishedTrailShot() { return take(shot) }
        guard !isHoldingTrail else { return }
        finishTrails()
    }

    private func finishTrails() {
        displays.forEach { $0.laser.finishStroke(style: style) }
        isDrawing = false
        syncIdleTimer()
    }

    private func reportHold() {
        onHold(isDrawing || keysArmLaser)
    }

    /// The ring, the long-press ring and the laser dot follow the pointer.
    private func follow(_ point: CGPoint, drawing: Bool) {
        guard windowsShown else { return }
        _ = placeRing(at: point)
        _ = placeHole(at: point)
        for display in displays {
            display.pulses.moveHold(to: local(point, in: display.frame))
        }
        _ = moveDot(to: point, drawing: drawing)
    }

    /// Within reach of a display: an effect near the edge also shows on the display next to it.
    private func isNear(_ point: CGPoint, _ frame: CGRect, reach: Double) -> Bool {
        frame.insetBy(dx: -reach, dy: -reach).contains(point)
    }

    /// A global point in a display's own coordinates (origin bottom left, like the layers).
    private func local(_ point: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
    }

    // MARK: Ring

    /// The ring shows only on the displays the pointer is on or near.
    @discardableResult
    private func placeRing(at point: CGPoint) -> Bool {
        let reach = 22 * style.pointerScale * style.ringSize + style.ringLineWidth
        var changed = false
        for display in displays {
            let spot = isNear(point, display.frame, reach: reach) ? local(point, in: display.frame) : nil
            if display.ring.place(at: spot, style: style) { changed = true }
        }
        return changed
    }

    // MARK: Hole

    /// Keeps the pixel under the pointer clear on every display, so a screenshot app that picks the
    /// window under the pointer finds the window below instead of the overlay. Closed while a laser
    /// screenshot with its trail in it is taken.
    @discardableResult
    private func placeHole(at point: CGPoint) -> Bool {
        var changed = false
        for display in displays {
            let spot = isHoldingTrail ? nil : local(point, in: display.frame)
            if display.hole.place(hole: spot, in: display.effects.bounds) { changed = true }
        }
        return changed
    }

    // MARK: Pulses

    /// A pulse, and a long-press ring if the press lasts, on the displays the point is on or near.
    private func pressPulse(at point: CGPoint, isLeft: Bool) {
        guard settings.pulses(isLeft: isLeft) else { return }
        for display in displays where isNear(point, display.frame, reach: pulseReach) {
            let spot = local(point, in: display.frame)
            display.pulses.pulse(at: spot, style: style)
            if settings.pulseShowsHold { display.pulses.beginHold(at: spot, style: style) }
        }
    }

    /// Ends a long-press ring; after a long press, a pulse goes out from where it was let go.
    private func releasePulse(at point: CGPoint) {
        for display in displays where display.pulses.endHold() {
            display.pulses.pulse(at: local(point, in: display.frame), style: style)
        }
    }

    /// How far a pulse reaches from its point.
    private var pulseReach: Double { style.pulseRadius }

    // MARK: Laser

    /// The dot shows only on the displays the pointer is on or near, and leaves the one it moved
    /// away from at once. When it isn't shown for this move, it is left to fade.
    @discardableResult
    private func moveDot(to point: CGPoint, drawing: Bool) -> Bool {
        guard settings.laserDotShows(drawing: drawing) else { return false }
        let reach = 16 * style.laserSize
        var changed = false
        for display in displays {
            if isNear(point, display.frame, reach: reach) {
                display.laser.moveDot(to: local(point, in: display.frame), style: style)
                changed = true
            } else if display.laser.hideDot() {
                changed = true
            }
        }
        return changed
    }

    /// A trail is drawn on every display, so a drag can cross from one to the next.
    private func startTrail(at point: CGPoint) {
        trailNumber += 1
        trailBounds = CGRect(origin: point, size: .zero)
        isDrawing = true
        displays.forEach { $0.laser.startStroke(at: local(point, in: $0.frame), style: style) }
    }

    private func extendTrail(to point: CGPoint) {
        trailBounds = trailBounds?.union(CGRect(origin: point, size: .zero))
        displays.forEach { $0.laser.extendStroke(to: local(point, in: $0.frame), style: style) }
    }

    // MARK: Screenshots

    /// The screenshot the trail that just ended asks for, if any. Each trail asks once. While a
    /// zoom is up, it can take everything the zoom shows instead of the area around the trail.
    private func finishedTrailShot() -> LaserShot? {
        defer { trailBounds = nil }
        let overlays = windows.map { CGWindowID($0.windowNumber) }
        let zoom = zoomedArea()
        guard settings.takesLaserShot(zoomed: zoom != nil), let trailBounds,
              let aroundTrail = LaserShot(settings: settings, trail: trailBounds, reach: style.laserTrailReach,
                                          overlayWindows: overlays) else { return nil }
        guard settings.laserShotWholeZoom, let zoom else { return aroundTrail }
        return LaserShot(settings: settings, area: zoom, overlayWindows: overlays)
    }

    /// With the trail wanted in the picture, it stays on screen until the capture is done, then
    /// fades as usual, unless a newer trail has replaced it by then. Either way the drawing only
    /// ends once the capture is done, so a zoom held still for it stays put for the picture.
    private func take(_ shot: LaserShot) {
        displays.forEach { $0.laser.joinStroke() }
        isHoldingTrail = shot.includesTrail
        if !shot.includesTrail { displays.forEach { $0.laser.finishStroke(style: style) } }
        let number = trailNumber
        Task {
            await shot.take()
            isHoldingTrail = false
            // A newer drawing under way keeps its zoom; its own screenshot ends it.
            guard number == trailNumber else { return }
            finishTrails()
            onShotTaken(shot)
        }
    }

    /// While the laser blocks clicks and its keys are held, the windows take the mouse: the drag draws, and the
    /// app underneath gets no click to select text with. A drag already under way keeps its owner.
    private func updateCapture(keysHeld: Bool) {
        let capture = !tap.isRunning && blocksClicks && keysHeld
        guard capture != isCapturing, NSEvent.pressedMouseButtons == 0 else { return }
        isCapturing = capture
        windows.forEach { $0.ignoresMouseEvents = !capture }
    }

    /// A release that never reached us, e.g. over a window that kept it, still ends the press.
    private func endLostPress() {
        let hasHold = displays.contains { $0.pulses.hasActiveHold }
        guard tapOwnsDrag || isDrawing || hasHold else { return }
        if tapOwnsDrag {
            // A dropped press never reaches the session's button state, so ask the hardware.
            guard !CGEventSource.buttonState(.hidSystemState, button: .left) else { return }
            tapOwnsDrag = false
        }
        guard NSEvent.pressedMouseButtons == 0 else { return }
        release(at: PointerSpot.current)
    }

    // MARK: Event tap

    /// A press with the laser's keys held starts a trail, and it and everything up to its release are
    /// dropped, so the app underneath never sees the drag. Other presses pass untouched.
    private func tapEvent(_ type: CGEventType, _ event: CGEvent) -> MouseEventTap.Verdict {
        let point = screenPoint(of: event)
        switch type {
        case .leftMouseDown: return tapPress(event, at: point)
        case .leftMouseDragged where tapOwnsDrag:
            follow(point, drawing: true)
            extendTrail(to: point)
            return .drop
        case .leftMouseUp where tapOwnsDrag:
            tapOwnsDrag = false
            release(at: point)
            return .drop
        default: return .pass
        }
    }

    private func tapPress(_ event: CGEvent, at point: CGPoint) -> MouseEventTap.Verdict {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
        tapOwnsDrag = settings.laserKeysHeld(in: flags) && settings.laserDraws(keysHeld: true)
        guard tapOwnsDrag else { return .pass }
        showWindows()
        press(at: point, isLeft: true, keysHeld: true)
        return .drop
    }
}

/// One display's layers, and its frame in global coordinates.
private struct DisplayLayers {
    let frame: CGRect
    /// Holds the ring, laser and pulses, masked by `hole`.
    let effects: NSView
    let hole: PointerHoleMask
    let ring: RingLayerView
    let laser: LaserLayerView
    let pulses: PulseLayerView
}

// MARK: - What's on screen

/// Colors and sizes for drawing, worked out once per change instead of on every frame.
struct HighlightStyle: Equatable {
    var showsRing = false
    var ringColor = RGBA(red: 1, green: 1, blue: 1)
    var pulseColor = RGBA(red: 1, green: 1, blue: 1)
    /// The pair's dark color, drawn just wider behind each pulse line, as the laser's outline is;
    /// nil with the outline turned off.
    var pulseOutline: RGBA?
    /// How much wider the outline is than the colored line it sits behind: both sides together.
    var pulseOutlineExtra = 2.0
    var laser = LaserColors(glow: RGBA(red: 1, green: 0, blue: 0), outline: RGBA(red: 0, green: 0, blue: 0),
                            middle: RGBA(red: 1, green: 0, blue: 0), center: RGBA(red: 1, green: 1, blue: 1))
    var pointerScale = 1.0
    var pulseSize = 1.0
    /// The Length of Ring and Ripple, and Frost's own.
    var sharedPulseDuration = 0.45
    var frostDuration = PointerHighlight.defaultFrostDuration
    /// How fast Bokeh plays against its clip.
    var bokehSpeed = PointerHighlight.defaultBokehSpeed
    /// How soft Bokeh's shapes are against its clip.
    var bokehBlur = 1.0
    /// The shapes Bokeh's clicks use: nil for every shape at the clip's rates.
    var bokehShapes: [BokehShape]?
    /// Every color Bokeh draws.
    var bokehPalette = BokehPalette.clip
    /// Seconds the chosen style's pulse plays: Bokeh plays its clip at its own speed.
    var pulseDuration: Double {
        get { Self.duration(of: pulseStyle, shared: sharedPulseDuration, frost: frostDuration, bokehSpeed: bokehSpeed) }
        set {
            if pulseStyle == .frost { frostDuration = newValue } else { sharedPulseDuration = newValue }
        }
    }

    /// Seconds a pulse of `style` plays: Bokeh's clip at its speed, Frost's own Length, or the shared one.
    private static func duration(of style: PulseStyle, shared: Double, frost: Double, bokehSpeed: Double) -> Double {
        switch style {
        case .bokeh: BokehBurst.clipLength / bokehSpeed
        case .frost: frost
        case .ring, .ripple: shared
        }
    }
    var showsHold = true
    var pulseStyle = PulseStyle.ring
    var laserSize = 1.0
    var laserLook = LaserLook.classic
    /// Whether the laser has an edge: off when the Outline setting is None.
    var laserOutlined = false
    /// How solid the laser's edge is, from 0.05 to 1.
    var laserOutlineOpacity = 1.0
    var ringSize = 1.0
    var trailFade = 0.9
    var ringFill = 0.18
    var ringLineWidth = 3.0
    var ringOpacity = 0.9
    var pulseLineWidth = 4.0
    var pulseGrowth = 1.8
    var pulseOpacity = 0.95
    var rippleWaves = 3
    var rippleGrowth = 2.2
    var rippleSpacing = 0.15
    var rippleLineWidth = 3.0
    var rippleOpacity = 0.9
    var frostGrowth = 3.0
    var frostShards = 6
    var frostFlash = true
    var frostColors = FrostColors.ice
    var holdDelay = 0.35
    var holdSize = 0.55
    var holdFill = 0.35
    var holdLineWidth = 3.0
    var holdBreathes = true
    var dotFade = 0.42
    var classicTrailOpacity = 0.95
    var laserGlow = 0.2
    var goodNotesFadeOut = 0.35
    var goodNotesRim = 2.4

    init() {}

    @MainActor
    init(settings: PointerHighlight, pair: PointerPair, pointerScale: Double) {
        showsRing = settings.showsRing
        ringColor = settings.ringColor(for: pair)
        pulseColor = settings.pulseColor(for: pair)
        frostColors = settings.frostColors(for: pair)
        pulseOutline = settings.pulseOutlined ? pair.darkColor : nil
        pulseOutlineExtra = settings.pulseOutlineWidth * 2
        laser = settings.laserColors(for: pair)
        self.pointerScale = pointerScale
        pulseSize = settings.pulseSize
        sharedPulseDuration = settings.pulseDuration
        frostDuration = settings.frostDuration
        bokehSpeed = settings.bokehSpeed
        bokehBlur = settings.bokehBlur
        bokehShapes = settings.bokehShapes
        bokehPalette = settings.bokehPalette(for: pair)
        showsHold = settings.pulseShowsHold
        pulseStyle = settings.pulseStyle
        laserSize = settings.laserSize
        laserLook = settings.laserLook
        laserOutlined = settings.laserOutline != .none
        laserOutlineOpacity = settings.laserOutlineOpacity
        ringSize = settings.ringSize
        trailFade = settings.laserTrailFade
        takeRingAndPulseLooks(settings)
        takeLaserLooks(settings)
    }

    @MainActor
    private mutating func takeRingAndPulseLooks(_ settings: PointerHighlight) {
        (ringFill, ringLineWidth, ringOpacity) = (settings.ringFill, settings.ringLineWidth, settings.ringOpacity)
        (pulseLineWidth, pulseGrowth, pulseOpacity) = (settings.pulseLineWidth, settings.pulseGrowth, settings.pulseOpacity)
        (rippleWaves, rippleGrowth, rippleSpacing) = (settings.rippleWaves, settings.rippleGrowth, settings.rippleSpacing)
        (rippleLineWidth, rippleOpacity) = (settings.rippleLineWidth, settings.rippleOpacity)
        (frostGrowth, frostShards, frostFlash) = (settings.frostGrowth, settings.frostShards, settings.frostFlash)
        (holdDelay, holdSize, holdFill) = (settings.holdDelay, settings.holdSize, settings.holdFill)
        (holdLineWidth, holdBreathes) = (settings.holdLineWidth, settings.holdBreathes)
    }

    @MainActor
    private mutating func takeLaserLooks(_ settings: PointerHighlight) {
        (dotFade, classicTrailOpacity, laserGlow) = (settings.laserDotFade, settings.laserTrailOpacity, settings.laserGlow)
        (goodNotesFadeOut, goodNotesRim) = (settings.laserFadeOut, settings.laserRim)
    }
}

extension HighlightStyle {
    /// Seconds each ripple wave takes, so the last one, leaving `rippleSpacing` after the one
    /// before it, still ends with the pulse.
    var rippleWaveLength: Double {
        pulseDuration * max(1 - rippleSpacing * Double(rippleWaves - 1), 0.2)
    }

    /// Seconds after the click that wave `index` leaves.
    func rippleDelay(_ index: Int) -> Double { pulseDuration * rippleSpacing * Double(index) }

    /// The Frost pulse's timeline at this size: its ring grows to `frostGrowth` times the base.
    var frost: FrostBurst { FrostBurst(radius: 44 * pointerScale * pulseSize * frostGrowth / 2) }

    /// The Bokeh pulse's timeline at this size: the clip's, scaled by Size.
    var bokeh: BokehBurst { BokehBurst(base: 44 * pointerScale * pulseSize, softness: bokehBlur) }

    /// A ripple wave thins to a third of its starting width as it spreads.
    var rippleEndLineWidth: Double { rippleLineWidth / 3 }

    /// How far a pulse reaches from its point at its widest, its line included.
    var pulseRadius: Double {
        if pulseStyle == .frost { return frost.reach }
        if pulseStyle == .bokeh { return bokeh.reach }
        let base = 44 * pointerScale * pulseSize
        let (growth, line) = pulseStyle == .ring ? (pulseGrowth, pulseLineWidth) : (rippleGrowth, rippleLineWidth)
        return base * growth / 2 + line + pulseOutlineExtra
    }
}

extension HighlightStyle {
    /// The dot's layers, bottom first, each a disc `size` wide, already scaled by `laserSize`.
    var laserDotParts: [LaserPart] {
        switch laserLook {
        case .classic:
            return scaled([LaserPart(laser.glow, 32, opacity: laserGlow * 0.9), LaserPart(laser.outline, 16, opacity: laserOutlineOpacity),
                           LaserPart(laser.middle, 13), LaserPart(laser.center, 11)])
        case .goodNotes:
            // Measured from GoodNotes on a 1:1 display: a solid disc about 7pt wide, barely glowing.
            guard laserOutlined else { return scaled([LaserPart(laser.glow, 7, blur: 1.5)]) }
            // With an edge: the glow alone underneath, so it spreads beyond the edge without
            // tinting it, then the edge, then the disc.
            return scaled([LaserPart(laser.glow, 7, blur: 1.5), LaserPart(laser.outline, 7, opacity: laserOutlineOpacity, rim: goodNotesRim),
                           LaserPart(laser.glow, 7)])
        }
    }

    /// How far the trail reaches past the points it passes through: half its widest line and that
    /// line's glow.
    var laserTrailReach: Double {
        laserTrailParts.map { $0.width / 2 + $0.blur }.max() ?? 0
    }

    /// The trail's layers, bottom first, each a line `size` wide, already scaled by `laserSize`.
    var laserTrailParts: [LaserPart] {
        switch laserLook {
        case .classic:
            return scaled([LaserPart(laser.glow, 14, opacity: laserGlow), LaserPart(laser.outline, 6, opacity: laserOutlineOpacity),
                           LaserPart(laser.middle, 4), LaserPart(laser.center, 2)])
        case .goodNotes:
            // Measured from GoodNotes: a line up to 14pt wide around a white core about a third of
            // it, glowing about half as bright as the line at its edge and fading out some 9pt
            // beyond. These are the widest; `LaserPace` thins them as the pointer speeds up.
            guard laserOutlined else {
                return scaled([LaserPart(laser.glow, 14, blur: 4), LaserPart(laser.center, 4.4)])
            }
            // With an edge, built like the dot: glow, edge, line, then the core.
            return scaled([LaserPart(laser.glow, 14, blur: 4), LaserPart(laser.outline, 14, opacity: laserOutlineOpacity, rim: goodNotesRim),
                           LaserPart(laser.glow, 14), LaserPart(laser.center, 4.4)])
        }
    }

    /// GoodNotes thins its trail as the pointer speeds up; Classic keeps one width. Its edge,
    /// `goodNotesRim` wider than the line, keeps that width however fast the pointer moves.
    var trailVariesWithSpeed: Bool { laserLook == .goodNotes }

    /// A trail's opacity while it's drawn: GoodNotes draws it solid.
    var trailOpacity: Double { laserLook == .goodNotes ? 1 : classicTrailOpacity }

    /// How long a finished trail stays at full opacity, out of `trailFade`, before fading. Classic
    /// fades from the release; GoodNotes holds it and fades over the last `goodNotesFadeOut` seconds.
    var trailHold: Double { laserLook == .goodNotes ? max(trailFade - goodNotesFadeOut, 0) : 0 }

    /// A finished trail's opacity `elapsed` seconds after the release.
    func trailOpacity(after elapsed: Double) -> Double {
        let fading = max(trailFade - trailHold, 0.01)
        return trailOpacity * (1 - min(max((elapsed - trailHold) / fading, 0), 1))
    }

    private func scaled(_ parts: [LaserPart]) -> [LaserPart] {
        parts.map {
            LaserPart($0.color, $0.size * laserSize, opacity: $0.opacity, blur: $0.blur * laserSize,
                      rim: $0.rim * laserSize)
        }
    }
}

/// One layer of the laser: a color, how wide it is, and how far its glow spreads, if it has one.
struct LaserPart: Equatable {
    var color: RGBA
    var size: Double
    var opacity: Double
    /// The radius of a glow in `color` around the layer; 0 for none.
    var blur: Double
    /// Width added to `size` that doesn't thin with speed, as for an edge; 0 for none.
    var rim: Double

    init(_ color: RGBA, _ size: Double, opacity: Double = 1, blur: Double = 0, rim: Double = 0) {
        (self.color, self.size, self.opacity, self.blur, self.rim) = (color, size, opacity, blur, rim)
    }

    /// The full width at its widest, rim included.
    var width: Double { size + rim }
}

/// The laser's soft glow, the outline around its core, and the core's middle and center.
struct LaserColors: Equatable {
    var glow: RGBA
    var outline: RGBA
    var middle: RGBA
    var center: RGBA
}

struct Pulse: Equatable {
    /// Every pulse grows out of a dot this wide (1pt radius) under the pointer, so it reads as
    /// spreading from the click.
    static let startSide = 2.0

    let point: CGPoint
    let start: TimeInterval
    /// Picks the Frost style's shards and the Bokeh style's squares, so the same pulse draws the same ones on every frame.
    var seed: UInt64 = 0
}

/// A press held longer than a click: a small filled ring under the pointer until release, when it
/// fades and a click pulse goes out from it. A quick click never shows it.
struct Hold: Equatable {
    /// How long the ring takes to grow in, and to fade after release. How long a press must last
    /// first, and the ring's size, are `HighlightStyle.holdDelay` and `holdSize`.
    static let grow: TimeInterval = 0.15
    static let release: TimeInterval = 0.12

    var point: CGPoint
    let start: TimeInterval
    var releasedAt: TimeInterval?
}

/// The laser dot, which fades over `HighlightStyle.dotFade` from its last move.
struct LaserDot: Equatable {
    let point: CGPoint
    let updatedAt: TimeInterval
}

struct LaserStroke: Equatable {
    var points: [CGPoint]
    /// Each point's share of the widest line, from how fast the pointer was moving there.
    var shares: [Double] = []
    var finishedAt: TimeInterval?
}

/// Everything a highlight picture draws, like the previews in Preferences, in its own coordinates.
@MainActor
@Observable
final class HighlightScene {
    var style = HighlightStyle()
    var pointer = CGPoint.zero
    var pulses: [Pulse] = []
    var hold: Hold?
    var laserDot: LaserDot?
    var strokes: [LaserStroke] = []
    private var pace = LaserPace()
    /// Bumped on every change, so the canvases redraw.
    var revision = 0

    /// Something is fading, so the canvases keep animating.
    var isAnimating: Bool { !pulses.isEmpty || hold != nil || laserDot != nil || !strokes.isEmpty }

    /// The laser dot follows the pointer.
    func move(to point: CGPoint, now: TimeInterval, settings: PointerHighlight) {
        pointer = point
        if hold?.releasedAt == nil { hold?.point = point }
        guard settings.laserDotShows(drawing: false) else { return }
        laserDot = LaserDot(point: point, updatedAt: now)
    }

    /// Dragging moves the dot and, with the trail on, draws.
    func drag(to point: CGPoint, now: TimeInterval, keysHeld: Bool, settings: PointerHighlight) {
        move(to: point, now: now, settings: settings)
        guard settings.laserDraws(keysHeld: keysHeld) else { return }
        if settings.laserDotShows(drawing: true) { laserDot = LaserDot(point: point, updatedAt: now) }
        extendStroke(to: point, now: now)
    }

    /// A click starts a pulse, and a laser trail with the left button; both when both are on.
    func press(at point: CGPoint, now: TimeInterval, isLeft: Bool, keysHeld: Bool, settings: PointerHighlight) {
        pointer = point
        if isLeft, settings.laserDraws(keysHeld: keysHeld) { startStroke(at: point, now: now) }
        guard settings.pulses(isLeft: isLeft) else { return }
        pulses.append(Pulse(point: point, start: now, seed: .random(in: .min ... .max)))
        if settings.pulseShowsHold { hold = Hold(point: point, start: now) }
    }

    func startStroke(at point: CGPoint, now: TimeInterval) {
        pace = LaserPace()
        let share = pace.share(at: point, time: now)
        strokes.append(LaserStroke(points: [point, point], shares: [share, share]))
    }

    /// Adds a point to the stroke being drawn, skipping ones too close to the last.
    func extendStroke(to point: CGPoint, now: TimeInterval) {
        guard let index = strokes.lastIndex(where: { $0.finishedAt == nil }) else { return startStroke(at: point, now: now) }
        guard let last = strokes[index].points.last, hypot(last.x - point.x, last.y - point.y) >= 2.5 else { return }
        strokes[index].points.append(point)
        strokes[index].shares.append(pace.share(at: point, time: now))
    }

    /// The button came up: ends the trail and, after a long press, fades the held ring and sends
    /// a pulse out from where it was let go.
    func release(at time: TimeInterval) {
        finishStroke(at: time)
        guard let held = hold, held.releasedAt == nil else { return }
        guard time - held.start >= style.holdDelay else { hold = nil; return }
        hold = Hold(point: held.point, start: held.start, releasedAt: time)
        pulses.append(Pulse(point: held.point, start: time, seed: .random(in: .min ... .max)))
    }

    func finishStroke(at time: TimeInterval) {
        guard let index = strokes.lastIndex(where: { $0.finishedAt == nil }) else { return }
        strokes[index].finishedAt = time
    }

    /// Removes faded items. True when something was removed.
    func prune(at now: TimeInterval) -> Bool {
        let before = liveCount
        pulses.removeAll { now - $0.start > style.pulseDuration }
        strokes.removeAll { stroke in stroke.finishedAt.map { now - $0 > style.trailFade } ?? false }
        if let dot = laserDot, now - dot.updatedAt > style.dotFade { laserDot = nil }
        if let released = hold?.releasedAt, now - released > Hold.release { hold = nil }
        return liveCount != before
    }

    /// How many things are on screen, to tell when pruning removed one.
    private var liveCount: Int {
        pulses.count + strokes.count + (laserDot == nil ? 0 : 1) + (hold == nil ? 0 : 1)
    }

    func clear() {
        pulses = []
        hold = nil
        strokes = []
        laserDot = nil
    }
}
