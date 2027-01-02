import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

/// Pointer Colors' own zoom: a live capture of the display under the pointer, drawn magnified in
/// a window that clicks pass through. It works over every app because it never asks the app.
///
/// The zoom window and the app's other overlays, like the ring, are left out of the capture, so it
/// doesn't film itself. The app's ordinary windows, like Preferences, are filmed like any other.
/// It grows in from 1×, and shrinks back before it goes, over `animationLength` seconds.
///
/// With `staysPut`, a whole-screen zoom stays where it zoomed in, like macOS Smart Zoom. Each display
/// has a zoom of its own (`DisplayZooms`), which stays on it while the pointer visits the others.
@MainActor
final class ScreenZoom {
    private(set) var isZoomed = false { didSet { if isZoomed, !oldValue { onZoomIn?() } } }
    /// Called as it zooms in, before anything shows.
    var onZoomIn: (() -> Void)?
    var amount = MagicMouseZoom.defaultAmount
    var style = ZoomStyle.wholeScreen
    /// The lens's width and height, in points.
    var lensSize = MagicMouseZoom.defaultLensSize
    var lensShape = LensShape.rectangle
    /// Where the lens sits relative to the pointer.
    var lensPlacement = LensPlacement.onPointer
    /// Which part of the display the lens magnifies, and Pointer spot's fraction for `.pointerSpot`.
    var lensView = LensView.centred
    var lensViewSpot = MagicMouseZoom.defaultLensViewSpot
    /// Where the lens grows out of and shrinks back into.
    var lensGrowth = LensGrowth.nearestEdge
    /// The lens outline's color, read each time it zooms in.
    var lensBorderColor: () -> RGBA = { MagicMouseZoom.whiteBorder }
    /// People you share your screen with see the zoom too. Off, the zoom is hidden from screen
    /// sharing and recording, and they see the screen as it is.
    var showsInScreenShare = true {
        didSet { panel?.sharingType = sharingType }
    }
    /// A whole-screen zoom stays where it zoomed in rather than following the pointer.
    var staysPut = true
    /// Holds the zoom where the pointer is now, as if the pointer stayed there, until set back.
    /// A lens, or a whole-screen zoom that follows the pointer, stops following it.
    var isHeld = false {
        didSet { heldPointer = isHeld ? NSEvent.mouseLocation : nil }
    }
    private var heldPointer: CGPoint?
    /// The pointer's last spot on this zoom's display. With the pointer on another display, a lens or
    /// a zoom that follows the pointer stops here, and follows again once the pointer is back.
    private var lastPointerHere: CGPoint?
    /// The global area the zoom covers on screen: the whole display, or the lens; nil when not zoomed.
    var shownArea: CGRect? { isZoomed ? panel?.frame : nil }
    /// Whether this zoom still owns a visible overlay panel (including during shrink-out animation).
    var isActive: Bool { isZoomed || panel != nil }
    /// Called after the zoom window and capture are torn down so shared GPU caches can be released when idle.
    var onFinished: (() -> Void)?
    /// Where the zoom takes the pointer to be: where it was held, or where it is.
    private var pointer: CGPoint { heldPointer ?? NSEvent.mouseLocation }
    private var sharingType: NSWindow.SharingType { showsInScreenShare ? .readOnly : .none }
    /// How the screen's picture is enlarged: the display's smoothing, or a sharp picture of our own.
    var upscaling = ZoomUpscaling.smooth {
        didSet {
            sharpener?.reset()
            imageLayer.contents = latestFrame?.surface
        }
    }
    /// Seconds zooming in or out takes; 0 jumps.
    var animationLength: TimeInterval {
        get { animation.length }
        set { animation.length = newValue }
    }

    private var panel: NSPanel?
    private let imageLayer = CALayer()
    private var stream: SCStream?
    private lazy var output = ZoomStreamOutput { [weak self] frame, source in self?.received(frame, from: source) }
    /// Draws Sharp and Sharper over the capture; created on demand while zoomed and torn down on finish()
    /// so CAMetalLayer IOSurface drawables (~63–95 MB per 4K display) are never retained while idle.
    private var sharpener: ZoomSharpener?

    private func activeSharpener() -> ZoomSharpener? {
        if let sharpener { return sharpener }
        guard let created = ZoomSharpener() else { return nil }
        imageLayer.addSublayer(created.layer)
        sharpener = created
        return created
    }
    /// The capture's newest frame, and how many have come, so a sharp picture is drawn again.
    private var latestFrame: HeldFrame?
    private var frameCount = 0
    private var displayLink: CADisplayLink?
    private var screenFrame = CGRect.zero
    private var keyMonitors: [Any] = []
    private var animation = ZoomAnimation(length: MagicMouseZoom.defaultAnimationLength)
    private var lastTick: CFTimeInterval?
    /// Eases the lens to a new side of the pointer, and when it last moved.
    private var lensGlide = LensGlide()
    private var lastLensMove: CFTimeInterval?
    /// Where the pointer was when it zoomed in, in units of the display from its top left.
    private var anchor: CGPoint?
    /// The part of the display a whole-screen zoom shows now, in the same units.
    private var shownRect: CGRect?
    /// How far scrolls have slid a zoom that stays put from where it zoomed in, in the same units.
    private var slide = CGVector.zero
    /// Snapshot of the last rendered static whole-screen state so idle display-link ticks skip CA transactions.
    private var lastWholeScreenState: WholeScreenState?
    /// Snapshot of the last rendered lens state so stationary ticks skip CA transactions and Metal redraws.
    private var lastLensState: LensState?

    private struct WholeScreenState: Equatable {
        let shown: CGRect
        let frameCount: Int
        let upscaling: ZoomUpscaling
        let settlesMetalFX: Bool
    }

    private struct LensState: Equatable {
        let shown: CGRect
        let part: CGRect
        let cornerRadius: CGFloat
        let frameCount: Int
        let upscaling: ZoomUpscaling
        let settlesMetalFX: Bool
    }

    func toggle() {
        isZoomed ? zoomOut() : zoomIn()
    }

    func zoomIn() {
        guard !isZoomed else { return }
        // Still shrinking away, so grow back from where it is.
        guard panel == nil else { isZoomed = true; animation.target = 1; return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return }
        guard ScreenRecordingAccess.isAllowed else { return ScreenRecordingAccess.request() }
        isZoomed = true
        // Held from before it zoomed in: held here instead.
        if isHeld { heldPointer = mouse }
        slide = .zero
        anchor = CGPoint(x: (mouse.x - screen.frame.minX) / screen.frame.width,
                         y: (screen.frame.maxY - mouse.y) / screen.frame.height)
        Task { await startCapture(on: screen) }
    }

    /// Shrinks back to 1×, then goes. Not `animated`, it goes at once.
    func zoomOut(animated: Bool = true) {
        guard isZoomed || panel != nil else { return }
        isZoomed = false
        animation.target = 0
        guard !animated || panel == nil || animation.length == 0 else { return }
        finish()
    }

    /// Takes the window and the capture away.
    private func finish() {
        animation = ZoomAnimation(length: animation.length)
        lastTick = nil
        lensGlide.reset()
        lastLensMove = nil
        shownRect = nil
        lastWholeScreenState = nil
        lastLensState = nil
        slide = .zero
        anchor = nil
        lastPointerHere = nil

        displayLink?.invalidate()
        displayLink = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = nil
        sharpener?.reset()
        sharpener?.layer.removeFromSuperlayer()
        sharpener = nil
        CATransaction.commit()
        latestFrame = nil
        keyMonitors.forEach(NSEvent.removeMonitor)
        keyMonitors = []
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
        onFinished?()
    }

    // MARK: Capture

    private func startCapture(on screen: NSScreen) async {
        do {
            show(on: screen)
            let stream = try await makeStream(for: screen)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            // Its own from the start, so its first frames aren't taken for an older capture's.
            self.stream = stream
            try await stream.startCapture()
            // Zoomed out meanwhile, and maybe in again with a capture of its own.
            guard self.stream === stream else { try? await stream.stopCapture(); return }
            guard isZoomed else { try? await stream.stopCapture(); return finish() }
        } catch {
            zoomOut(animated: false)
        }
    }

    private func makeStream(for screen: NSScreen) async throws -> SCStream {
        let pid = ProcessInfo.processInfo.processIdentifier
        let content = try await Self.contentListingApp(pid)
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
            throw CocoaError(.featureUnsupported)
        }
        // Leaving out the whole app also leaves out windows it shows later, like the zoom itself,
        // which macOS may not have listed yet. Its ordinary windows, like Preferences, sit on
        // layer 0 and are filmed like any other app's.
        let ownApp = content.applications.filter { $0.processID == pid }
        let ordinary = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
        let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: ordinary)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
        configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
        // Every frame the display shows, up to its own top rate, like 120 on ProMotion.
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(screen.maximumFramesPerSecond, 60)))
        // Full RGB, the display's own pixels. The default, 4:2:0 YCbCr, keeps color at a quarter
        // of the resolution: colored text and edges blur, and some colors shift.
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        // Triple-buffered for smooth 120 Hz ProMotion capture; freed completely when zoom ends.
        configuration.queueDepth = 3
        return SCStream(filter: filter, configuration: configuration, delegate: nil)
    }

    /// The shareable content once it lists this app. Only a listed app can be left out of a capture,
    /// and macOS lists an app only while it has a window on screen: the zoom window was just ordered
    /// front and may not be listed yet, and with no other window of ours showing, the app wasn't left
    /// out and the zoom filmed itself, magnifying its own picture over and over.
    private static func contentListingApp(_ pid: pid_t) async throws -> SCShareableContent {
        for _ in 1...listingAttempts {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            if content.applications.contains(where: { $0.processID == pid }) { return content }
            try await Task.sleep(for: listingRetryDelay)
        }
        // Better no zoom than one that films itself.
        throw CocoaError(.featureUnsupported)
    }

    /// Up to about a second for macOS to list the zoom window. Measured, it was always listed a
    /// second after the capture started.
    private static let listingAttempts = 50
    private static let listingRetryDelay = Duration.milliseconds(20)

    // MARK: Window

    /// Just under the app's overlays, so the ring, the laser and the click pulses draw over the
    /// zoom at the pointer. They're left out of the capture, so above it is the only place they show.
    static let level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)

    /// Creates the borderless overlay panel with window transitions disabled so ordering out at
    /// 1× doesn't play macOS's default NSPanel shrink-and-fade ghost animation over the desktop.
    static func makePanel(frame: CGRect, sharingType: NSWindow.SharingType) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        panel.sharingType = sharingType
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        return panel
    }

    private func show(on screen: NSScreen) {
        screenFrame = screen.frame
        let panel = Self.makePanel(frame: screen.frame, sharingType: sharingType)
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.addSublayer(imageLayer)

        panel.contentView = view
        styleLayer()
        animation.target = 1
        self.panel = panel
        place()
        panel.orderFrontRegardless()
        displayLink = view.displayLink(target: self, selector: #selector(tick(_:)))
        displayLink?.add(to: .main, forMode: .common)
        watchEscape()
    }

    private func styleLayer() {
        let isLens = style == .lens
        // A layer of its own animates every change unless told not to: the last zoom's lens border
        // would fade out over a whole-screen zoom.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        imageLayer.contentsGravity = .resize
        imageLayer.cornerRadius = 0
        imageLayer.masksToBounds = isLens
        imageLayer.borderWidth = isLens ? 2 : 0
        let border = lensBorderColor()
        imageLayer.borderColor = CGColor(srgbRed: border.red, green: border.green, blue: border.blue, alpha: border.alpha)
        // Clear until the first frame arrives, so the screen shows through rather than black.
        imageLayer.backgroundColor = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        // The animation waits for the first frame of the capture.
        if latestFrame != nil {
            animation.advance(by: lastTick.map { link.timestamp - $0 } ?? 0)
            lastTick = link.timestamp
        }
        guard isZoomed || !animation.isFinished else { return finish() }
        place()
    }

    /// Moves the lens to the pointer and shows the part of the display under it. The zoom stays on the
    /// display it zoomed in on: with the pointer on another one, it stops where the pointer left, still zoomed.
    private func place() {
        guard let panel else { return }
        if screenFrame.contains(self.pointer) { lastPointerHere = self.pointer }
        let mouse = lastPointerHere ?? ZoomGeometry.kept(self.pointer, inside: screenFrame, margin: 0)
        let pointer = CGPoint(x: (mouse.x - screenFrame.minX) / screenFrame.width,
                              y: (screenFrame.maxY - mouse.y) / screenFrame.height)
        let grown = animation.eased
        let shownAmount = 1 + (amount - 1) * grown
        if style == .lens {
            lastWholeScreenState = nil
            placeLens(in: panel, at: mouse, amount: shownAmount, grown: grown)
        } else {
            lastLensState = nil
            placeWholeScreen(pointer: pointer, amount: shownAmount)
        }
    }

    private func placeWholeScreen(pointer: CGPoint, amount shownAmount: Double) {
        let focus = staysPut ? anchor ?? pointer : pointer
        let around = ZoomGeometry.wholeScreen(pointer: focus, amount: shownAmount)
        let shown = staysPut ? ZoomGeometry.slid(around, by: slide).rect : around
        shownRect = shown
        let state = WholeScreenState(shown: shown, frameCount: frameCount, upscaling: upscaling,
                                     settlesMetalFX: animation.isFinished)
        guard state != lastWholeScreenState else { return }
        lastWholeScreenState = state
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let targetFrame = CGRect(origin: .zero, size: screenFrame.size)
        if imageLayer.frame != targetFrame { imageLayer.frame = targetFrame }
        showPart(shown)
        CATransaction.commit()
    }

    /// Slides a whole-screen zoom that stays put the way a scroll of `delta` moves content (points on
    /// screen, positive to the right and down), and returns the part of `delta` the display's edges
    /// stopped. Any other zoom leaves all of it to the app.
    func scroll(_ delta: CGVector) -> CGVector {
        guard isZoomed, style == .wholeScreen, staysPut, let shown = shownRect else { return delta }
        // Points on screen per unit of the display, at the amount it's zoomed to now.
        let perUnit = CGSize(width: screenFrame.width / shown.width, height: screenFrame.height / shown.height)
        // Content following the finger means the view moving the other way.
        let wanted = CGVector(dx: -delta.dx / perUnit.width, dy: -delta.dy / perUnit.height)
        let leftover = ZoomGeometry.slid(shown, by: wanted).leftover
        slide.dx += wanted.dx - leftover.dx
        slide.dy += wanted.dy - leftover.dy
        return CGVector(dx: -leftover.dx * perUnit.width, dy: -leftover.dy * perUnit.height)
    }

    /// The spot of the display a whole-screen zoom that stays put draws at `point`, in global event
    /// coordinates (from the top left of the main display), so a click there can be sent to what the
    /// zoom shows; nil when it isn't zoomed that way or `point` is on another display.
    func shownSpot(at point: CGPoint) -> CGPoint? {
        guard isZoomed, style == .wholeScreen, staysPut, let shown = shownRect else { return nil }
        // The display's top edge in event coordinates, which run down from the main display's top.
        let top = (NSScreen.screens.first?.frame.maxY ?? screenFrame.maxY) - screenFrame.maxY
        let local = CGPoint(x: (point.x - screenFrame.minX) / screenFrame.width, y: (point.y - top) / screenFrame.height)
        guard (0...1).contains(local.x), (0...1).contains(local.y) else { return nil }
        let spot = ZoomGeometry.shownSpot(local, in: shown)
        return CGPoint(x: screenFrame.minX + spot.x * screenFrame.width, y: top + spot.y * screenFrame.height)
    }

    /// The lens grows out of its starting point to where its placement puts it, its picture magnifying as it does.
    private func placeLens(in panel: NSPanel, at mouse: CGPoint, amount: Double, grown: Double) {
        // On the display, from its top left, as the placement measures it.
        let local = CGPoint(x: mouse.x - screenFrame.minX, y: screenFrame.maxY - mouse.y)
        let lens = glidedLensFrame(pointer: local, lens: lensShape.size(width: lensSize))
        // On whole pixels, so the picture lands on the screen's pixels one to one, never blurred by a resample.
        let shown = ZoomGeometry.pixelAligned(lensGrowth.frame(grown, lens: lens, pointer: local), scale: panel.backingScaleFactor)
        let cornerRadius = lensShape.cornerRadius(for: shown.size)
        let area = lensView.shownArea(pointer: local, lens: shown, amount: amount, spot: lensViewSpot)
        let part = CGRect(x: area.minX / screenFrame.width, y: area.minY / screenFrame.height,
                          width: area.width / screenFrame.width, height: area.height / screenFrame.height)
        let state = LensState(shown: shown, part: part, cornerRadius: cornerRadius, frameCount: frameCount,
                              upscaling: upscaling, settlesMetalFX: animation.isFinished)
        guard state != lastLensState else { return }
        lastLensState = state
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let panelFrame = CGRect(x: screenFrame.minX + shown.minX, y: screenFrame.maxY - shown.maxY,
                                width: shown.width, height: shown.height)
        if panel.frame != panelFrame { panel.setFrame(panelFrame, display: false) }
        let layerFrame = CGRect(origin: .zero, size: shown.size)
        if imageLayer.frame != layerFrame { imageLayer.frame = layerFrame }
        if imageLayer.cornerRadius != cornerRadius { imageLayer.cornerRadius = cornerRadius }
        showPart(part)
        CATransaction.commit()
    }

    /// Where the placement puts the lens, reached by easing its offset from the pointer, so it glides
    /// to a new side yet follows the pointer at once.
    private func glidedLensFrame(pointer: CGPoint, lens: CGSize) -> CGRect {
        let target = lensPlacement.frame(pointer: pointer, lens: lens, screen: screenFrame.size)
        let now = CACurrentMediaTime()
        let offset = lensGlide.step(toward: CGVector(dx: target.minX - pointer.x, dy: target.minY - pointer.y),
                                    after: lastLensMove.map { now - $0 } ?? 0,
                                    snaps: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        lastLensMove = now
        let frame = CGRect(origin: CGPoint(x: pointer.x + offset.dx, y: pointer.y + offset.dy), size: lens)
        return lensPlacement.staysOnScreen ? LensPlacement.kept(frame, in: screenFrame.size) : frame
    }

    /// A new frame of the current capture. It shows straight away, unless a sharp picture covers it,
    /// which is drawn from it on the next display frame.
    private func received(_ frame: HeldFrame, from source: ObjectIdentifier) {
        // A capture still stopping sends a last few frames, maybe of another display.
        guard let stream, ObjectIdentifier(stream) == source else { return }
        latestFrame = frame
        frameCount += 1
        if sharpener?.isShowing != true {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer.contents = frame.surface
            CATransaction.commit()
        }
    }

    /// Shows `part` of the display (units from its top left) across the image layer. A sharp choice
    /// draws it over the capture in this same frame; until it first does, the capture shows smoothed.
    /// During grow/shrink animation (`!animation.isFinished`), MetalFX uses ephemeral Lanczos sharpening
    /// on the same Metal layer so animation stays 120 Hz smooth with zero throwaway 85 MB MetalFX stages.
    private func showPart(_ part: CGRect) {
        imageLayer.contentsRect = ZoomGeometry.layerRect(part)
        guard let configured = upscaling.enlargement, let frame = latestFrame else { return }
        let enlargement: ZoomEnlargement = (configured == .metalFX && !animation.isFinished)
            ? .lanczos(sharpening: SharpEnlarger.metalFXSharpening)
            : configured
        guard let sharpener = activeSharpener(), sharpener.canDraw(enlargement) else { return }
        let scale = panel?.backingScaleFactor ?? 1
        if sharpener.layer.frame != imageLayer.bounds { sharpener.layer.frame = imageLayer.bounds }
        let size = CGSize(width: imageLayer.bounds.width * scale, height: imageLayer.bounds.height * scale)
        sharpener.show(frame, number: frameCount, part: part, size: size, enlargement: enlargement)
        // Covered by the sharp picture, so the window server needn't draw the capture too.
        if sharpener.isShowing, imageLayer.contents != nil { imageLayer.contents = nil }
    }

    /// Esc zooms out, in any app, when the pointer is on this zoom's display; other displays keep
    /// theirs. Seeing keys pressed in other apps needs Accessibility.
    private func watchEscape() {
        let isEscape: (NSEvent) -> Bool = { [weak self] event in
            Int(event.keyCode) == kVK_Escape && self?.screenFrame.contains(NSEvent.mouseLocation) == true
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            if isEscape(event) { MainActor.assumeIsolated { self?.zoomOut() } }
        }) { keyMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard isEscape(event) else { return event }
            self?.zoomOut()
            return nil
        }) { keyMonitors.append(local) }
    }
}
