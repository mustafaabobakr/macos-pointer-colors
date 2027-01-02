import AppKit
import XCTest
@testable import PointerColors

/// Everything drawn over the screen, in real windows: laser strokes that go on and on, storms of clicks,
/// displays coming and going, the battery label and the pointer locator.
///
/// The windows are almost clear, so they don't get in the way; what they cost to draw is the same.
/// Clicks are handed to the app's own event queue and never reach the Mac.
@MainActor
final class StressOverlayTests: XCTestCase {
    private var screen: NSScreen { NSScreen.screens[0] }

    override func setUp() async throws {
        try Stress.require()
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    override func tearDown() async throws { PointerSpot.arrow = nil }

    private func panel(showing view: NSView, on screen: NSScreen) -> NSPanel {
        let panel = ScreenZoom.makePanel(frame: screen.frame, sharingType: .none)
        panel.alphaValue = 0.02
        panel.contentView = view
        panel.orderFrontRegardless()
        return panel
    }

    // MARK: Laser

    /// What one more point costs once a stroke already has this many.
    func testLaserStrokeGrowsLonger() {
        for look in LaserLook.allCases {
            var style = HighlightStyle()
            (style.laserLook, style.laserOutlined, style.laserSize) = (look, true, 1.5)
            for length in [250, 1_000, 4_000] {
                let view = LaserLayerView(frame: CGRect(origin: .zero, size: screen.frame.size))
                let panel = panel(showing: view, on: screen)
                view.startStroke(at: spiral(0), style: style, time: 0)
                for step in 1...length { view.extendStroke(to: spiral(step), style: style, time: Double(step) / 125) }
                CATransaction.flush()
                var step = length
                Stress.scene("laser.\(look.rawValue) points=\(length) at 125 a second") {
                    for _ in 0..<125 {
                        step += 1
                        view.extendStroke(to: spiral(step), style: style, time: Double(step) / 125)
                        Stress.pump(1.0 / 125)
                    }
                }
                Stress.each("laser.\(look.rawValue) one point at \(length)", count: 20, runs: 3) {
                    step += 1
                    view.extendStroke(to: spiral(step), style: style, time: Double(step) / 125)
                    CATransaction.flush()
                }
                panel.orderOut(nil)
            }
        }
    }

    /// A scribble that stays on the display however long it gets.
    private func spiral(_ step: Int) -> CGPoint {
        let turn = Double(step) * 0.05, size = screen.frame.size
        return CGPoint(x: size.width / 2 + cos(turn) * size.width * 0.4 * sin(turn * 0.037), y: size.height / 2 + sin(turn) * size.height * 0.4)
    }

    // MARK: Clicks

    /// Twenty clicks a second in each style, through the real overlay on every display.
    func testClickStorm() throws {
        for (style, blur) in [(PulseStyle.ring, 1.0), (.ripple, 1), (.frost, 1), (.bokeh, 1), (.bokeh, 0)] {
            let settings = PointerHighlight(defaults: Stress.defaults(self)), name = blur == 0 ? "bokeh without blur" : style.rawValue
            (settings.frostShards, settings.bokehBlur) = (12, blur)
            (settings.pulseOn, settings.laserOn, settings.showsRing, settings.pulseStyle) = (true, false, false, style)
            let overlay = HighlightOverlay(settings: settings, pair: { .featured }, pointerScale: { 2.5 })
            PointerSpot.arrow = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
            Stress.pump(0.2)
            overlay.windows.forEach { $0.alphaValue = 0.02 }
            Stress.scene("clicks.\(name) before") { Stress.pump(1) }
            Stress.scene("clicks.\(name) 20 a second") {
                for _ in 0..<60 { click(); Stress.pump(0.05) }
            }
            XCTAssertTrue(overlay.windows.contains(where: \.isVisible), "The clicks reached the overlay")
            // The overlay hears real clicks too, so someone using the Mac meanwhile can keep it up a little longer.
            let patience = Date(timeIntervalSinceNow: 15)
            while overlay.windows.contains(where: \.isVisible), Date.now < patience { Stress.pump(0.25) }
            XCTAssertFalse(overlay.windows.contains(where: \.isVisible), "The windows leave once everything has faded")
            settings.pulseOn = false
            Stress.pump(0.1)
        }
    }

    private func click() {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    // MARK: Displays and settings

    /// A display that keeps moving: each time the overlay makes its windows again, and the old ones must go.
    func testWindowsRebuiltFiftyTimes() throws {
        let settings = PointerHighlight(defaults: Stress.defaults(self))
        (settings.pulseOn, settings.showsRing) = (true, true)
        let overlay = HighlightOverlay(settings: settings, pair: { .featured }, pointerScale: { 1 })
        Stress.pump(0.2)
        XCTAssertEqual(overlay.windows.count, NSScreen.screens.count)
        let old = NSHashTable<NSPanel>.weakObjects()
        let before = Stress.Usage.now()
        Stress.scene("displays.rebuild x50") {
            for _ in 0..<50 {
                autoreleasepool {
                    overlay.windows.forEach { old.add($0); $0.alphaValue = 0.02 }
                    overlay.windows.first?.setFrame(CGRect(x: 10, y: 10, width: 300, height: 300), display: false)
                    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
                }
                Stress.pump(0.02)
            }
        }
        Stress.pump(1)
        let alive = old.allObjects.filter { window in !overlay.windows.contains { $0 === window } }.count
        Stress.report("displays.old windows still alive", ["count": Double(alive), "of": Double(50 * NSScreen.screens.count),
                                                           "foot_change_MB": Stress.Usage.now().footprint - before.footprint])
        (settings.pulseOn, settings.showsRing) = (false, false)
        Stress.pump(0.1)
    }

    /// A settings slider dragged as fast as it goes, with the overlay following every change.
    func testSettingsStorm() {
        let settings = PointerHighlight(defaults: Stress.defaults(self))
        (settings.pulseOn, settings.showsRing) = (true, true)
        let overlay = HighlightOverlay(settings: settings, pair: { .featured }, pointerScale: { 2 })
        Stress.pump(0.2)
        overlay.windows.forEach { $0.alphaValue = 0.02 }
        var size = 0.5
        Stress.each("settings.slider step", count: 200) { size = size > 1.9 ? 0.5 : size + 0.01; settings.ringSize = size; Stress.pump(0.0005) }
        Stress.each("settings.overlay refresh", count: 200) { overlay.refresh() }
        (settings.pulseOn, settings.showsRing) = (false, false)
        Stress.pump(0.1)
    }

    // MARK: Battery label and locator

    func testBatteryLabelShownAgainAndAgain() {
        let label = PointerBatteryLabel()
        PointerSpot.arrow = CGPoint(x: screen.frame.midX, y: screen.frame.minY + 60)
        label.show(50, redLevel: 20, position: .belowRight)
        Stress.pump(0.3)
        Stress.scene("label.shown again x300") {
            for level in 0..<300 { label.show(level % 100, redLevel: 20, position: .belowRight); Stress.pump(0.002) }
        }
        Stress.pump(0.5)
        Stress.report("label.after", ["foot_MB": Stress.Usage.now().footprint, "windows": Double(NSApp.windows.count)])
        label.show(nil, redLevel: 20, position: .belowRight)
    }

    func testLocatorOverAndOver() {
        let locator = PointerLocator(defaults: Stress.defaults(self), pair: { .featured }, pointerScale: { 2 })
        PointerSpot.arrow = CGPoint(x: screen.frame.midX, y: screen.frame.minY + 200)
        Stress.scene("locator.reveal x40") { for _ in 0..<40 { locator.reveal(); Stress.pump(0.05) } }
        Stress.pump(1.2)
        XCTAssertFalse(NSApp.windows.contains { $0.isVisible && $0.frame.height < 700 && $0.level == .screenSaver }, "The ring's window leaves")
    }

    // MARK: The pointer's size

    /// A press's 60 sizes a second, each 1% apart so nobody sees it, and back.
    func testPointerSizeSteps() throws {
        let access = UniversalAccessCore.shared
        let size = try XCTUnwrap(access.shownCursorScale())
        Stress.scene("press.nothing") { Stress.pump(2) }
        Stress.scene("press.60 sizes a second at \(size)") {
            for step in 0..<120 { _ = access.showCursorScale(size - Double(step % 2) * 0.01); Stress.pump(1.0 / 60) }
        }
        XCTAssertTrue(access.showCursorScale(size))
        Stress.scene("press.size read 500 times a second") {
            for _ in 0..<1_000 { _ = access.shownCursorScale(); Stress.pump(0.002) }
        }
    }
}
