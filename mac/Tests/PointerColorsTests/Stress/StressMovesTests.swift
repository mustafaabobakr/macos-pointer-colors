import AppKit
import XCTest
@testable import PointerColors

/// What each feature costs while the mouse moves, at a usual and at a gaming mouse's rate.
///
/// The only stress test that touches the Mac itself: it nudges the real pointer by one point and back, from wherever
/// it is, and never presses anything. So it also needs POINTER_STRESS_MOVES=1, and Accessibility for the app it runs from.
@MainActor
final class StressMovesTests: XCTestCase {
    override func setUp() async throws {
        try Stress.require()
        try XCTSkipUnless(ProcessInfo.processInfo.environment["POINTER_STRESS_MOVES"] != nil, "Set POINTER_STRESS_MOVES=1 to let it nudge the pointer")
        try XCTSkipUnless(AXIsProcessTrusted(), "Needs Accessibility")
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    /// Runs the run loop only when something arrives, as the app does.
    private func wait(_ seconds: Double) {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            autoreleasepool {
                if let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
            }
        }
    }

    private func nudge(_ name: String) {
        for rate in [125, 1_000] {
            wait(0.2)
            let before = Stress.Usage.now(), moves = Self.moves, start = Date.now
            let done = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                Self.nudgePointer(rate: rate, seconds: 1.5)
                done.signal()
            }
            wait(1.5)
            let after = Stress.Usage.now(), seconds = Date.now.timeIntervalSince(start), count = max(Double(Self.moves &- moves), 1)
            _ = done.wait(timeout: .now() + 3)
            Stress.report("moves.\(name) at \(rate) Hz", ["moves_s": count / seconds, "app_cpu_pct": (after.cpu - before.cpu) / seconds / 10,
                                                          "kinstr_move": (after.instructions - before.instructions) / count * 1_000,
                                                          "app_mW": (after.energy - before.energy) / seconds])
        }
    }

    /// Moves the pointer a point to one side and back from wherever it is. Never a button.
    nonisolated private static func nudgePointer(rate: Int, seconds: Double) {
        let source = CGEventSource(stateID: .hidSystemState)
        for step in 0..<Int(Double(rate) * seconds) {
            guard let here = CGEvent(source: nil)?.location else { return }
            let spot = CGPoint(x: here.x + (step.isMultiple(of: 2) ? 1 : -1), y: here.y)
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: spot, mouseButton: .left)?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 1 / Double(rate))
        }
    }

    private static var moves: UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .mouseMoved) }

    /// A listen-only tap on a thread of its own that only checks which display the pointer is on: the least a feature that
    /// waits for the pointer to cross to another display could cost.
    private static func withListeningThread(_ body: () -> Void) throws {
        nonisolated(unsafe) var loop: CFRunLoop?
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            let callback: CGEventTapCallBack = { _, _, event, _ in
                _ = CGRect(x: 0, y: 0, width: 100_000, height: 100_000).contains(event.location)
                return Unmanaged.passUnretained(event)
            }
            guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                               eventsOfInterest: 1 << CGEventType.mouseMoved.rawValue, callback: callback, userInfo: nil) else { ready.signal(); return }
            loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            ready.signal()
            CFRunLoopRun()
            CFMachPortInvalidate(port)
        }
        thread.start()
        ready.wait()
        _ = try XCTUnwrap(loop, "The tap can be made")
        body()
        loop.map(CFRunLoopStop)
    }

    func testNothingOn() throws {
        nudge("nothing on")
        try Self.withListeningThread { self.nudge("one listening tap on its own thread") }
    }

    func testHighlight() {
        let settings = PointerHighlight(defaults: Stress.defaults(self))
        (settings.pulseOn, settings.laserOn, settings.laserDot, settings.showsRing) = (true, true, .hidden, false)
        settings.laserNeedsKeys = true
        let overlay = HighlightOverlay(settings: settings, pair: { .featured }, pointerScale: { 2 })
        nudge("click pulses and laser on, nothing drawn")
        settings.showsRing = true
        wait(0.2)
        overlay.windows.forEach { $0.alphaValue = 0.02 }
        nudge("ring around the pointer")
        (settings.pulseOn, settings.laserOn, settings.showsRing) = (false, false, false)
        wait(0.2)
    }

    /// Moves are heard again the moment something is drawn: the see-through hole that lets a screenshot app find the window below
    /// must stay under the pointer while a pulse fades, on the first click and on later ones.
    func testTheHoleFollowsWhileAPulseFades() throws {
        let settings = PointerHighlight(defaults: Stress.defaults(self))
        (settings.pulseOn, settings.laserOn, settings.showsRing, settings.pulseDuration) = (true, false, false, 1.5)
        let overlay = HighlightOverlay(settings: settings, pair: { .featured }, pointerScale: { 1 })
        wait(0.3)
        overlay.windows.forEach { $0.alphaValue = 0.02 }
        for round in 1...2 {
            XCTAssertFalse(overlay.windows.contains(where: \.isVisible), "Nothing is drawn before click \(round)")
            NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1).map { NSApp.postEvent($0, atStart: false) }
            wait(0.1)
            XCTAssertTrue(overlay.windows.contains(where: \.isVisible))
            var misses = 0
            for step in 0..<20 {
                Self.nudgePointer(rate: 1_000, seconds: 0.001 * Double(1 + step % 2))
                wait(0.02)
                if !isHoleUnderThePointer(overlay) { misses += 1 }
            }
            XCTAssertLessThanOrEqual(misses, 1, "The hole was under the pointer after each move of round \(round)")
            let patience = Date(timeIntervalSinceNow: 15)
            while overlay.windows.contains(where: \.isVisible), Date.now < patience { wait(0.25) }
        }
        settings.pulseOn = false
        wait(0.1)
    }

    /// The hole is what the mask's four pieces leave open on the display the pointer is on.
    private func isHoleUnderThePointer(_ overlay: HighlightOverlay) -> Bool {
        let pointer = NSEvent.mouseLocation
        guard let window = overlay.windows.first(where: { $0.frame.contains(pointer) }),
              let pieces = window.contentView?.subviews.first?.layer?.mask?.sublayers?.map(\.frame) else { return false }
        let spot = CGPoint(x: pointer.x - window.frame.minX, y: pointer.y - window.frame.minY)
        return pieces.count == 4 && !pieces.contains { $0.insetBy(dx: 0.25, dy: 0.25).contains(spot) }
    }

    func testAutomaticPairs() {
        let settings = AppSettings(defaults: Stress.defaults(self))
        settings.perDisplayColors = true
        let automation = Automation(settings: settings, applyPair: { _ in }, applyScale: { _ in }, showPair: { _ in }, showDisplay: { _, _ in }, mainPairID: { nil })
        nudge("a pair for each display")
        automation.perAppColors = true
        nudge("a pair for each display and app")
        (automation.perAppColors, automation.perDisplayColors) = (false, false)
    }

    /// Two features that each hear moves: turning one's off shows only in what the other still costs.
    func testHighlightWithAPairForEachDisplay() {
        let highlight = PointerHighlight(defaults: Stress.defaults(self)), settings = AppSettings(defaults: Stress.defaults(self))
        (highlight.pulseOn, highlight.laserOn, highlight.laserDot, highlight.laserNeedsKeys) = (true, true, .hidden, true)
        settings.perDisplayColors = true
        let overlay = HighlightOverlay(settings: highlight, pair: { .featured }, pointerScale: { 2 })
        let automation = Automation(settings: settings, applyPair: { _ in }, applyScale: { _ in }, showPair: { _ in }, showDisplay: { _, _ in }, mainPairID: { nil })
        nudge("highlight on, nothing drawn, and a pair for each display")
        XCTAssertFalse(overlay.windows.contains(where: \.isVisible))
        automation.perDisplayColors = false
        (highlight.pulseOn, highlight.laserOn) = (false, false)
        wait(0.1)
    }

    func testBatteryLabel() {
        let label = PointerBatteryLabel()
        label.show(50, redLevel: 20, position: .belowRight)
        nudge("battery label under the pointer")
        label.show(nil, redLevel: 20, position: .belowRight)
    }

    func testHoverFocus() {
        let hover = HoverFocus(defaults: Stress.defaults(self))
        hover.delay = 1
        hover.isOn = true
        nudge("hover focus")
        hover.isOn = false
    }
}
