import AppKit
import Observation

/// A double tap on a Magic Mouse zooms in on whatever is under the pointer, in any app and on any
/// display, and the next double tap, or Esc, zooms back out. Each display zooms by itself. Over an app in `nativeZoomApps` the
/// double tap is left to macOS's own Smart Zoom instead. Pointer Colors draws the zoom itself,
/// from a screen capture, so it needs Screen Recording.
@MainActor
@Observable
final class MagicMouseZoom {
    var isOn: Bool { didSet { defaults.set(isOn, forKey: Key.isOn); update() } }
    var style: ZoomStyle {
        didSet {
            defaults.set(style.rawValue, forKey: Key.style)
            zooms.zoomOutAll(animated: false)
            zooms.forEach { $0.style = style }
            watchPointerEvents()
        }
    }
    /// A whole-screen zoom stays where it zoomed in, like macOS Smart Zoom, or follows the pointer.
    var motion: ZoomMotion {
        didSet {
            defaults.set(motion.rawValue, forKey: Key.motion)
            zooms.zoomOutAll(animated: false)
            zooms.forEach { $0.staysPut = motion == .stays }
            watchPointerEvents()
        }
    }
    /// With Stay where you zoomed, a Magic Mouse or trackpad scroll slides the whole-screen zoom's
    /// view, and the rest goes to the app once the view meets the display's edge.
    var scrollMoves: Bool { didSet { defaults.set(scrollMoves, forKey: Key.scrollMoves); watchPointerEvents() } }
    /// Which back and forward a sideways swipe stops while scrolls slide the zoom.
    var swipeBlock: ZoomSwipeBlock { didSet { defaults.set(swipeBlock.rawValue, forKey: Key.swipeBlock) } }
    /// How the zoom enlarges the screen's picture.
    var upscaling: ZoomUpscaling {
        didSet { defaults.set(upscaling.rawValue, forKey: Key.upscaling); zooms.forEach { $0.upscaling = upscaling } }
    }
    /// Who decides a double tap happened: macOS, Pointer Colors' own touch reading, or both.
    var tapDetection: TapDetection {
        didSet {
            defaults.set(tapDetection.rawValue, forKey: Key.tapDetection)
            votes = TapVotes(detection: tapDetection)
            watchSmartMagnify()
            watchOwnTaps()
        }
    }
    /// The event tap, for macOS's double tap or sending clicks to what a zoom that stays put shows,
    /// needs Accessibility.
    var needsAccessibility: Bool { isOn && (tapDetection.usesMacOS || sendsToView) }
    /// Clicks go to what the zoom shows: it's on, whole screen, staying put.
    private var sendsToView: Bool { isOn && style == .wholeScreen && motion == .stays }
    /// Scrolls slide the zoom now: it's on, whole screen, staying put, with Scroll to move the zoom.
    private var slidesWithScrolls: Bool { sendsToView && scrollMoves }
    /// Buttons' swipe to go back and forward waits: scrolls slide the zoom under the pointer, which is zoomed in.
    var stopsSwipeNavigation: Bool { slidesWithScrolls && swipeBlock.stopsButtonsSwipe && zooms.isZoomedUnderPointer }
    /// How many times larger things look.
    var amount: Double { didSet { defaults.set(amount, forKey: Key.amount); zooms.forEach { $0.amount = amount } } }
    /// The lens's width and height, in points.
    /// The lens's outline: white, the pointer pair's color, or `lensBorderColor`.
    var lensBorder: LensBorder { didSet { defaults.set(lensBorder.rawValue, forKey: Key.lensBorder) } }
    /// The outline's color when `lensBorder` is custom.
    var lensBorderColor: RGBA {
        didSet { defaults.set(try? JSONEncoder().encode(lensBorderColor), forKey: Key.lensBorderColor) }
    }
    /// The color highlights use for the pair on screen, set by the app.
    @ObservationIgnored var pairColor: () -> RGBA = { PointerPair.featured.highlightColor }
    /// A wide lens, a square one or a round one.
    var lensShape: LensShape { didSet { defaults.set(lensShape.rawValue, forKey: Key.lensShape); zooms.forEach { $0.lensShape = lensShape } } }
    /// Where the lens sits: on the pointer, or beside it in one of the ways that keep it in view.
    var lensPlacement: LensPlacement {
        didSet { defaults.set(lensPlacement.rawValue, forKey: Key.lensPlacement); zooms.forEach { $0.lensPlacement = lensPlacement } }
    }
    /// Which part of the display the lens magnifies.
    var lensView: LensView { didSet { defaults.set(lensView.rawValue, forKey: Key.lensView); zooms.forEach { $0.lensView = lensView } } }
    /// Where the pointer's tip sits in the picture for Pointer at a spot, as a fraction from its top left.
    var lensViewSpot: Double {
        didSet { defaults.set(lensViewSpot, forKey: Key.lensViewSpot); zooms.forEach { $0.lensViewSpot = lensViewSpot } }
    }
    /// Where the lens grows out of as it zooms in.
    var lensGrowth: LensGrowth { didSet { defaults.set(lensGrowth.rawValue, forKey: Key.lensGrowth); zooms.forEach { $0.lensGrowth = lensGrowth } } }
    var lensSize: Double {
        didSet { defaults.set(lensSize, forKey: Key.lensSize); zooms.zoomOutAll(animated: false); zooms.forEach { $0.lensSize = lensSize } }
    }
    /// Leaves a double tap over an app in `nativeZoomApps` to macOS's own Smart Zoom.
    var leavesNativeZoom: Bool { didSet { defaults.set(leavesNativeZoom, forKey: Key.leavesNativeZoom) } }
    /// Apps with macOS Smart Zoom of their own, for web pages, documents and images.
    var nativeZoomApps: [ZoomApp] {
        didSet { defaults.set(try? JSONEncoder().encode(nativeZoomApps), forKey: Key.nativeZoomApps) }
    }
    /// People you share your screen with in a call see the zoom too.
    var showsInScreenShare: Bool {
        didSet { defaults.set(showsInScreenShare, forKey: Key.showsInScreenShare); zooms.forEach { $0.showsInScreenShare = showsInScreenShare } }
    }
    /// While the laser's keys are held or it draws, a lens or a following zoom stays where it is, so
    /// the drawing stays over what it marks and its screenshot shows that part zoomed.
    var holdsForLaser: Bool {
        didSet { defaults.set(holdsForLaser, forKey: Key.holdsForLaser); if !holdsForLaser { holdZooms(false) } }
    }
    /// Seconds zooming in or out takes; 0 jumps.
    var animationLength: Double {
        didSet { defaults.set(animationLength, forKey: Key.animationLength); zooms.forEach { $0.animationLength = animationLength } }
    }
    /// Seconds the second tap may come after the first.
    var tapWindow: Double { didSet { defaults.set(tapWindow, forKey: Key.tapWindow); doubleTap.window = tapWindow } }
    /// Seconds a touch must last to count as a tap; shorter is a flicker of contact.
    var shortestTap: Double { didSet { defaults.set(shortestTap, forKey: Key.shortestTap); doubleTap.limits.shortest = shortestTap } }
    /// Seconds a touch may last and still count as a tap; longer is a rest.
    var longestTap: Double { didSet { defaults.set(longestTap, forKey: Key.longestTap); doubleTap.limits.longest = longestTap } }
    /// Points the pointer may move during a touch that still counts as a tap; farther is a finger
    /// brushing the mouse as it's moved.
    var tapTravel: Double { didSet { defaults.set(tapTravel, forKey: Key.tapTravel); doubleTap.limits.farthestTravel = tapTravel } }
    /// Seconds after a flicker of contact before a touch can be a tap again; sooner is the finger
    /// still settling on the mouse.
    /// The smallest finger contact that counts as a tap; smaller is a finger grazing the mouse.
    var lightestTap: Double {
        didSet { defaults.set(lightestTap, forKey: Key.lightestTap); doubleTap.limits.lightest = Float(lightestTap) }
    }
    var flickerSettle: Double {
        didSet { defaults.set(flickerSettle, forKey: Key.flickerSettle); doubleTap.limits.settleAfterFlicker = flickerSettle }
    }

    /// Smart zoom starts off, until it is turned on.
    nonisolated static let defaultIsOn = false
    nonisolated static let defaultStyle = ZoomStyle.wholeScreen
    /// Stays where it zoomed in, like macOS Smart Zoom.
    nonisolated static let defaultMotion = ZoomMotion.stays
    /// Like macOS Smart Zoom, which a scroll moves.
    nonisolated static let defaultScrollMoves = true
    nonisolated static let defaultSwipeBlock = ZoomSwipeBlock.both
    nonisolated static let defaultUpscaling = ZoomUpscaling.smooth
    nonisolated static let defaultTapDetection = TapDetection.macOS
    nonisolated static let defaultLensBorder = LensBorder.white
    nonisolated static let defaultLensShape = LensShape.rectangle
    nonisolated static let defaultLensPlacement = LensPlacement.onPointer
    nonisolated static let defaultLensView = LensView.centred
    nonisolated static let defaultLensGrowth = LensGrowth.nearestEdge
    nonisolated static let defaultLeavesNativeZoom = true
    nonisolated static let defaultShowsInScreenShare = true
    nonisolated static let defaultHoldsForLaser = true
    nonisolated static let amountRange = 1.5...5.0
    nonisolated static let amountStep = 0.1
    nonisolated static let defaultAmount = 2.0
    nonisolated static let lensSizeRange = 150.0...2000.0
    nonisolated static let lensSizeStep = 10.0
    /// White, a little see-through, as the lens has always been outlined.
    nonisolated static let whiteBorder = RGBA(red: 1, green: 1, blue: 1, alpha: 0.85)
    nonisolated static let defaultLensBorderColor = RGBA(red: 0.04, green: 0.52, blue: 1)
    nonisolated static let defaultLensSize = 300.0
    nonisolated static let lensViewSpotRange = 0.1...0.9
    nonisolated static let lensViewSpotStep = 0.05
    /// About a third in from the top left, leaving more of what's right of and below the arrow.
    nonisolated static let defaultLensViewSpot = 0.3
    nonisolated static let animationLengthRange = 0.0...0.6
    nonisolated static let animationLengthStep = 0.05
    nonisolated static let defaultAnimationLength = 0.35
    nonisolated static let tapWindowRange = 0.15...1.0
    /// 10 ms.
    nonisolated static let tapWindowStep = 0.01
    nonisolated static let shortestTapRange = 0.0...0.12
    /// 5 ms.
    nonisolated static let shortestTapStep = 0.005
    nonisolated static let longestTapRange = 0.12...0.6
    nonisolated static let longestTapStep = 0.01
    nonisolated static let tapTravelRange = 1.0...100.0
    nonisolated static let tapTravelStep = 1.0
    nonisolated static let lightestTapRange = 0.0...1.5
    nonisolated static let lightestTapStep = 0.05
    nonisolated static let flickerSettleRange = 0.0...1.0
    /// 10 ms.
    nonisolated static let flickerSettleStep = 0.01
    /// The double-click speed set in System Settings › Mouse.
    static var defaultTapWindow: Double {
        min(max(NSEvent.doubleClickInterval, tapWindowRange.lowerBound), tapWindowRange.upperBound)
    }

    /// The Magic Mouse's touches, read while the feature is on.
    let touches = MagicMouseTouches()
    @ObservationIgnored private let defaults: UserDefaults
    /// Each display zooms by itself.
    @ObservationIgnored private let zooms = DisplayZooms()
    @ObservationIgnored private var votes: TapVotes
    @ObservationIgnored private var doubleTap: MagicMouseDoubleTap
    @ObservationIgnored private var clickMonitors: [Any] = []
    @ObservationIgnored private let tap = MouseEventTap.shared

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOn = defaults.object(forKey: Key.isOn) as? Bool ?? Self.defaultIsOn
        let detection = defaults.string(forKey: Key.tapDetection).flatMap(TapDetection.init) ?? Self.defaultTapDetection
        tapDetection = detection
        votes = TapVotes(detection: detection)
        upscaling = defaults.string(forKey: Key.upscaling).flatMap(ZoomUpscaling.init) ?? Self.defaultUpscaling
        style = defaults.string(forKey: Key.style).flatMap(ZoomStyle.init) ?? Self.defaultStyle
        motion = defaults.string(forKey: Key.motion).flatMap(ZoomMotion.init) ?? Self.defaultMotion
        scrollMoves = defaults.object(forKey: Key.scrollMoves) as? Bool ?? Self.defaultScrollMoves
        swipeBlock = defaults.string(forKey: Key.swipeBlock).flatMap(ZoomSwipeBlock.init) ?? Self.defaultSwipeBlock
        amount = Self.clamped(defaults.object(forKey: Key.amount) as? Double ?? Self.defaultAmount, to: Self.amountRange)
        leavesNativeZoom = defaults.object(forKey: Key.leavesNativeZoom) as? Bool ?? Self.defaultLeavesNativeZoom
        nativeZoomApps = defaults.data(forKey: Key.nativeZoomApps)
            .flatMap { try? JSONDecoder().decode([ZoomApp].self, from: $0) } ?? ZoomApp.defaults
        showsInScreenShare = defaults.object(forKey: Key.showsInScreenShare) as? Bool ?? Self.defaultShowsInScreenShare
        holdsForLaser = defaults.object(forKey: Key.holdsForLaser) as? Bool ?? Self.defaultHoldsForLaser
        lensBorder = defaults.string(forKey: Key.lensBorder).flatMap(LensBorder.init) ?? Self.defaultLensBorder
        lensBorderColor = defaults.data(forKey: Key.lensBorderColor)
            .flatMap { try? JSONDecoder().decode(RGBA.self, from: $0) } ?? Self.defaultLensBorderColor
        lensShape = defaults.string(forKey: Key.lensShape).flatMap(LensShape.init) ?? Self.defaultLensShape
        lensPlacement = defaults.string(forKey: Key.lensPlacement).flatMap(LensPlacement.init) ?? Self.defaultLensPlacement
        lensView = defaults.string(forKey: Key.lensView).flatMap(LensView.init) ?? Self.defaultLensView
        lensViewSpot = Self.clamped(defaults.object(forKey: Key.lensViewSpot) as? Double ?? Self.defaultLensViewSpot,
                                    to: Self.lensViewSpotRange)
        lensGrowth = defaults.string(forKey: Key.lensGrowth).flatMap(LensGrowth.init) ?? Self.defaultLensGrowth
        lensSize = Self.clamped(defaults.object(forKey: Key.lensSize) as? Double ?? Self.defaultLensSize, to: Self.lensSizeRange)
        animationLength = Self.clamped(defaults.object(forKey: Key.animationLength) as? Double ?? Self.defaultAnimationLength,
                                       to: Self.animationLengthRange)
        let window = Self.clamped(defaults.object(forKey: Key.tapWindow) as? Double ?? Self.defaultTapWindow, to: Self.tapWindowRange)
        tapWindow = window
        doubleTap = MagicMouseDoubleTap(window: window)
        let limits = Self.storedTapLimits(defaults)
        (shortestTap, longestTap, tapTravel, flickerSettle) = (limits.shortest, limits.longest, limits.farthestTravel, limits.settleAfterFlicker)
        lightestTap = Double(limits.lightest)
        doubleTap.limits = limits
        zooms.make = { [weak self] in self?.makeZoom() ?? ScreenZoom() }
        zooms.onZoomIn = { [weak self] in self?.pausePointerEventsSoon() }
        touches.onFrame = { [weak self] fingers, time, size in self?.frame(fingers: fingers, at: time, size: size) }
        update()
    }

    /// The lens outline's color for the current choice.
    var borderColor: RGBA {
        switch lensBorder {
        case .white: Self.whiteBorder
        case .pair: pairColor()
        case .custom: lensBorderColor
        }
    }

    /// A new display's zoom, set up with the current settings.
    private func makeZoom() -> ScreenZoom {
        let zoom = ScreenZoom()
        zoom.style = style
        zoom.staysPut = motion == .stays
        zoom.amount = amount
        zoom.lensSize = lensSize
        zoom.lensShape = lensShape
        zoom.lensPlacement = lensPlacement
        zoom.lensView = lensView
        zoom.lensViewSpot = lensViewSpot
        zoom.lensGrowth = lensGrowth
        zoom.lensBorderColor = { [weak self] in self?.borderColor ?? Self.whiteBorder }
        zoom.animationLength = animationLength
        zoom.upscaling = upscaling
        zoom.showsInScreenShare = showsInScreenShare
        zoom.isHeld = isHeldForLaser
        return zoom
    }

    /// The laser wants the zooms held (its keys are held, or it's drawing) or lets them go.
    func laserHolds(_ wantsHold: Bool) {
        holdZooms(wantsHold && holdsForLaser)
    }

    /// Every display's zoom is held still for a laser drawing.
    @ObservationIgnored private(set) var isHeldForLaser = false

    private func holdZooms(_ held: Bool) {
        isHeldForLaser = held
        zooms.forEach { if $0.isHeld != held { $0.isHeld = held } }
    }

    /// A laser screenshot is done; it may ask to end the zoom under the pointer if it's of this style.
    func laserShotTaken(zoomOut: LaserShotZoomOut) {
        if zoomOut.endsZoom(style) { zooms.underPointer?.zoomOut() }
    }

    /// The global area the zoom under the pointer covers on screen; nil when that display isn't zoomed.
    var shownArea: CGRect? { zooms.underPointer?.shownArea }

    /// Adds the app at `url`, unless it's in the list already.
    func addNativeZoomApp(at url: URL) {
        guard let app = ZoomApp(url: url), !nativeZoomApps.contains(where: { $0.id == app.id }) else { return }
        nativeZoomApps.append(app)
    }

    /// Turns the listed app with `id` on or off, if it's still there.
    func setNativeZoomApp(_ id: ZoomApp.ID, isOn: Bool) {
        guard let index = nativeZoomApps.firstIndex(where: { $0.id == id }) else { return }
        nativeZoomApps[index].isOn = isOn
    }

    /// KeyPath-friendly binding for a listed native-zoom app's toggle.
    subscript(nativeZoomAppOn id: ZoomApp.ID) -> Bool {
        get { nativeZoomApps.first { $0.id == id }?.isOn ?? false }
        set { setNativeZoomApp(id, isOn: newValue) }
    }

    func removeNativeZoomApp(_ id: ZoomApp.ID) {
        nativeZoomApps.removeAll { $0.id == id }
    }

    /// Whether a double tap over the app with `bundleID` is left to macOS. Once Pointer Colors has
    /// zoomed in, its double tap always zooms back out.
    func leavesToMacOS(_ bundleID: String?, isZoomed: Bool) -> Bool {
        guard leavesNativeZoom, !isZoomed, let bundleID else { return false }
        return nativeZoomApps.contains { $0.isOn && $0.bundleID == bundleID }
    }

    private func frame(fingers: Int, at time: TimeInterval, size: Float) {
        guard doubleTap.frame(fingers: fingers, at: time, pointer: NSEvent.mouseLocation, size: size) else { return }
        let zoom = zooms.underPointer
        guard !leavesToMacOS(Self.appUnderPointer(), isZoomed: zoom?.isZoomed ?? false), votes.own(at: time) else { return }
        zoom?.toggle()
    }

    /// macOS recognized a double tap and is sending it to the app under the pointer. Over an app
    /// left to macOS it goes on; anywhere else Pointer Colors takes it, so the app doesn't zoom too.
    private func smartMagnify(_ event: CGEvent) -> MouseEventTap.Verdict {
        guard NSEvent(cgEvent: event)?.type == .smartMagnify else { return .pass }
        let time = CACurrentMediaTime()
        let zoom = zooms.underPointer
        guard !leavesToMacOS(Self.appUnderPointer(), isZoomed: zoom?.isZoomed ?? false) else { return .pass }
        if votes.macOS(at: time) { zoom?.toggle() }
        return .drop
    }

    /// Hears macOS's double tap while zoom is on and macOS has a say in it.
    private func watchSmartMagnify() {
        let listens = isOn && tapDetection.usesMacOS && !ScreenshotRenderer.isRendering
        tap.set(Key.smartMagnify, types: [Self.gestureEvent], handler: listens ? { [weak self] _, event in
            self?.smartMagnify(event) ?? .pass
        } : nil)
    }

    /// Pointer events a zoom that stays put sends on to what it shows under the arrow.
    private static let pointerEvents: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                                       .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                                       .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel]

    /// Hears the pointer's events while a zoom may stay put, and scrolls while they may slide it. The hooks are paused until a
    /// display is zoomed in, so moves, clicks and scrolls wait for the app only while there's something to do with them.
    private func watchPointerEvents() {
        let sends = sendsToView && !ScreenshotRenderer.isRendering
        if !sends { PointerSpot.arrow = nil }
        let isPaused = !needsPointerEvents
        tap.set(Key.sendToView, types: Self.pointerEvents, runsFirst: true, role: .answersAtTimes, isPaused: isPaused, handler: sends ? { [weak self] _, event in
            self?.sendToView(event)
            return .pass
        } : nil)
        let listens = slidesWithScrolls && !ScreenshotRenderer.isRendering
        tap.set(Key.scrollSlide, types: [.scrollWheel], role: .answersAtTimes, isPaused: isPaused, handler: listens ? { [weak self] _, event in
            self?.slide(with: event)
            return .pass
        } : nil)
    }

    /// A display is zoomed in, or was until now and the next event still has to put `PointerSpot.arrow` right.
    private var needsPointerEvents: Bool { zooms.isZoomed || PointerSpot.arrow != nil }

    /// Hooks in as a display zooms in, and out at the first event after the last one zoomed out. Once the event at hand is done
    /// with: a hook can't come or go while one is being answered. A zoom shows nothing before its first picture of the screen has
    /// come, which takes longer.
    private func pausePointerEventsSoon() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let isPaused = !needsPointerEvents
            tap.pause(Key.sendToView, isPaused)
            tap.pause(Key.scrollSlide, isPaused)
        }
    }

    /// macOS's arrow stays where it is while the zoom shows another part of the screen under it, so
    /// the event goes to the spot the zoom shows there: a click lands on what it shows.
    private func sendToView(_ event: CGEvent) {
        guard let spot = zooms.shownSpot(at: event.location) else {
            PointerSpot.arrow = nil
            if !zooms.isZoomed { pausePointerEventsSoon() }
            return
        }
        PointerSpot.arrow = PointerSpot.screenPoint(fromEvent: event.location)
        event.location = spot
    }

    /// A Magic Mouse or trackpad scroll slides the zoom under the pointer; the app gets what's left,
    /// none while the view moves and all of it past the display's edge. A wheel mouse's steps go on as they are.
    private func slide(with event: CGEvent) {
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0, let zoom = zooms.underPointer else { return }
        let scroll = ScrollEvent(event)
        guard scroll.delta != .zero else { return }
        let leftover = zoom.scroll(scroll.delta)
        // Nothing sideways reaches the app, so it can't swipe between pages.
        let sideways = swipeBlock.keepsSideways && zoom.isZoomed ? 0 : leftover.dx
        scroll.keep(CGVector(dx: sideways, dy: leftover.dy))
    }

    /// The event type macOS sends trackpad and Magic Mouse gestures as, smart magnify among them.
    nonisolated static let gestureEvent = CGEventType(rawValue: 29)!

    /// The bundle ID of the app whose window is under the pointer.
    private static func appUnderPointer() -> String? {
        let mouse = NSEvent.mouseLocation
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return WindowServer.owner(at: CGPoint(x: mouse.x, y: top - mouse.y))
            .flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
    }

    private func update() {
        watchSmartMagnify()
        watchPointerEvents()
        guard isOn else {
            touches.stop()
            zooms.zoomOutAll(animated: false)
            stopWatchingClicks()
            return
        }
        // A clip recording shows the settings only; it never reads the mouse's touches.
        guard !ScreenshotRenderer.isRendering else { return }
        watchOwnTaps()
        touches.start()
    }

    /// Reads the mouse's touches, and the clicks and scrolls that rule a tap out, only while Pointer
    /// Colors' own detection has a say. With macOS only, every touch frame was read to be ignored.
    private func watchOwnTaps() {
        let reads = tapDetection.usesOwnTaps
        // A finger already on the mouse as reading starts isn't the start of a tap.
        if reads, !touches.readsFrames { doubleTap.interrupt(at: CACurrentMediaTime()) }
        touches.readsFrames = reads
        guard isOn, reads, !ScreenshotRenderer.isRendering else { return stopWatchingClicks() }
        watchClicks()
    }

    private func stopWatchingClicks() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
    }

    /// A click's finger touches the mouse too, and so does a scroll's flick, so neither must count as a tap.
    private func watchClicks() {
        guard clickMonitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let time = event.timestamp
            MainActor.assumeIsolated { self?.doubleTap.interrupt(at: time) }
        }) { clickMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.doubleTap.interrupt(at: event.timestamp)
            return event
        }) { clickMonitors.append(local) }
    }

    /// Whether the tap limits are as they came.
    var hasDefaultTapLimits: Bool {
        TapLimits(shortest: shortestTap, longest: longestTap, farthestTravel: tapTravel,
                  settleAfterFlicker: flickerSettle, lightest: Float(lightestTap)) == TapLimits()
    }

    func restoreTapLimits() {
        let limits = TapLimits()
        (shortestTap, longestTap, tapTravel, flickerSettle) = (limits.shortest, limits.longest, limits.farthestTravel, limits.settleAfterFlicker)
        lightestTap = Double(limits.lightest)
    }

    private static func storedTapLimits(_ defaults: UserDefaults) -> TapLimits {
        func stored(_ key: String, _ fallback: Double, in range: ClosedRange<Double>) -> Double {
            clamped(defaults.object(forKey: key) as? Double ?? fallback, to: range)
        }
        return TapLimits(shortest: stored(Key.shortestTap, TapLimits.defaultShortest, in: shortestTapRange),
                         longest: stored(Key.longestTap, TapLimits.defaultLongest, in: longestTapRange),
                         farthestTravel: stored(Key.tapTravel, TapLimits.defaultFarthestTravel, in: tapTravelRange),
                         settleAfterFlicker: stored(Key.flickerSettle, TapLimits.defaultSettleAfterFlicker, in: flickerSettleRange),
                         lightest: Float(stored(Key.lightestTap, Double(TapLimits.defaultLightest), in: lightestTapRange)))
    }

    private static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private enum Key {
        static let isOn = "magicMouseZoom"
        static let style = "magicMouseZoomStyle"
        static let amount = "magicMouseZoomAmount"
        static let lensSize = "magicMouseZoomLensSize"
        static let tapWindow = "magicMouseZoomTapWindow"
        static let shortestTap = "magicMouseZoomShortestTap"
        static let longestTap = "magicMouseZoomLongestTap"
        static let tapTravel = "magicMouseZoomTapTravel"
        static let flickerSettle = "magicMouseZoomFlickerSettle"
        static let lightestTap = "magicMouseZoomLightestTap"
        static let animationLength = "magicMouseZoomAnimation"
        static let showsInScreenShare = "magicMouseZoomInScreenShare"
        static let leavesNativeZoom = "magicMouseZoomLeavesNative"
        static let nativeZoomApps = "magicMouseZoomNativeApps"
        static let motion = "magicMouseZoomMotion"
        static let holdsForLaser = "magicMouseZoomHoldsForLaser"
        static let lensShape = "magicMouseZoomLensShape"
        static let lensPlacement = "magicMouseZoomLensPlacement"
        static let lensView = "magicMouseZoomLensView"
        static let lensViewSpot = "magicMouseZoomLensViewSpot"
        static let lensGrowth = "magicMouseZoomLensGrowth"
        static let lensBorder = "magicMouseZoomLensBorder"
        static let lensBorderColor = "magicMouseZoomLensBorderColor"
        /// The event tap's name for hearing macOS's double tap.
        static let smartMagnify = "magicMouseZoomSmartMagnify"
        static let tapDetection = "magicMouseZoomTapDetection"
        static let upscaling = "magicMouseZoomUpscaling"
        static let scrollMoves = "magicMouseZoomScrollMoves"
        static let swipeBlock = "magicMouseZoomSwipeBlock"
        /// The event tap's name for the scrolls that slide the zoom.
        static let scrollSlide = "magicMouseZoomScrollSlide"
        /// The event tap's name for sending the pointer's events to what the zoom shows.
        static let sendToView = "magicMouseZoomSendToView"
    }
}
