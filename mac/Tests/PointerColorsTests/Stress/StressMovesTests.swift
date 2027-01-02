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
        everyone = Downstream()
    }

    /// Everything that moved the pointer during a test.
    private var everyone: Downstream?

    /// Someone using the mouse meanwhile spoils the test, pass or fail: run it again when this isn't 0.
    override func tearDown() async throws {
        guard let everyone else { return }
        everyone.stop()
        Stress.report("moves.from a real mouse during \(name)", ["count": Double(everyone.seen.filter { $0.type == .mouseMoved && $0.sender != getpid() }.count)])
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

    // MARK: Behavior

    /// The mouse events that reach apps, as the last listener in line sees them, on a thread of its own.
    private final class Downstream: @unchecked Sendable {
        struct Seen { let type: CGEventType, location: CGPoint, mark: Int64, sender: pid_t, at: TimeInterval }
        private let lock = NSLock()
        private var all: [Seen] = []
        private var loop: CFRunLoop?
        var seen: [Seen] { lock.withLock { all } }

        init?() {
            let ready = DispatchSemaphore(value: 0)
            let mask = [CGEventType.mouseMoved, .scrollWheel].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
            let thread = Thread { [self] in
                let callback: CGEventTapCallBack = { _, type, event, context in
                    let seen = Seen(type: type, location: event.location, mark: event.getIntegerValueField(.eventSourceUserData),
                                    sender: pid_t(event.getIntegerValueField(.eventSourceUnixProcessID)), at: ProcessInfo.processInfo.systemUptime)
                    let me = Unmanaged<Downstream>.fromOpaque(context!).takeUnretainedValue()
                    me.lock.withLock { me.all.append(seen) }
                    return Unmanaged.passUnretained(event)
                }
                guard let port = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
                                                   callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { ready.signal(); return }
                loop = CFRunLoopGetCurrent()
                CFRunLoopAddSource(loop, CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
                ready.signal()
                CFRunLoopRun()
                CFMachPortInvalidate(port)
            }
            thread.start()
            ready.wait()
            guard loop != nil else { return nil }
        }

        func stop() { loop.map(CFRunLoopStop) }
    }

    /// Moves the pointer to `point`, in event coordinates, as a mouse would.
    private func move(to point: CGPoint) {
        CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    /// This app's taps as macOS lists them: whether each makes events wait, is on, and hears moves.
    private func taps() -> [(waits: Bool, isOn: Bool, moves: Bool)] {
        var count: UInt32 = 0
        var list = [CGEventTapInformation](repeating: CGEventTapInformation(), count: 256)
        CGGetEventTapList(256, &list, &count)
        return list.prefix(Int(count)).filter { $0.tappingProcess == getpid() && $0.eventsOfInterest & (1 << CGEventType.mouseMoved.rawValue) != 0 }
            .map { ($0.options == .defaultTap, $0.enabled, true) }
    }

    /// The middle of every display, in event coordinates.
    private var middles: [CGPoint] {
        let top = NSScreen.screens[0].frame.maxY
        return NSScreen.screens.map { CGPoint(x: $0.frame.midX, y: top - $0.frame.midY) }
    }

    private func automation(_ shown: @escaping () -> Void) -> Automation {
        let settings = AppSettings(defaults: Stress.defaults(self))
        (settings.perDisplayColors, settings.perDisplaySizes) = (true, true)
        return Automation(settings: settings, applyPair: { _ in }, applyScale: { _ in }, showPair: { _ in }, showDisplay: { _, _ in shown() }, mainPairID: { nil })
    }

    /// Visits each display for a moment and comes back, twice over: each crossing applies that display's pair once, right away.
    private func crossDisplays(_ name: String, with automation: Automation, count: () -> Int) throws {
        let start = try XCTUnwrap(CGEvent(source: nil)?.location), home = automation.lastDisplayID
        var waits: [Double] = []
        for middle in middles + middles {
            for target in [middle, start] {
                let before = count(), was = automation.lastDisplayID, sent = ProcessInfo.processInfo.systemUptime
                move(to: target)
                while automation.lastDisplayID == was, ProcessInfo.processInfo.systemUptime - sent < 0.03 { wait(0.001) }
                guard automation.lastDisplayID != was else { continue }
                waits.append((ProcessInfo.processInfo.systemUptime - sent) * 1_000)
                XCTAssertEqual(count(), before + 1, "Each crossing applies once")
            }
            XCTAssertEqual(automation.lastDisplayID, home, "Back where it was")
        }
        XCTAssertEqual(waits.count, (NSScreen.screens.count - 1) * 4, "Every crossing was noticed")
        Stress.report("moves.crossing displays, \(name)", ["crossings": Double(waits.count), "middle_ms": waits.sorted()[waits.count / 2], "longest_ms": waits.max() ?? 0])
    }

    func testCrossingDisplays() throws {
        try XCTSkipIf(NSScreen.screens.count < 2, "Needs two displays")
        var shown = 0
        let automation = automation { shown += 1 }
        wait(0.3)
        try crossDisplays("as it runs", with: automation) { shown }
        (automation.perDisplayColors, automation.perDisplaySizes) = (false, false)
    }

    /// Accessibility taken away and given back while it runs: the monitors take over, then the tap again.
    func testCrossingDisplaysWithoutAccessibility() throws {
        try XCTSkipIf(NSScreen.screens.count < 2, "Needs two displays")
        defer { AccessibilityAccess.check = { AXIsProcessTrusted() } }
        var shown = 0
        let automation = automation { shown += 1 }
        wait(0.3)
        XCTAssertEqual(taps().filter(\.isOn).count, 1)
        AccessibilityAccess.check = { false }
        wait(2.3)
        XCTAssertTrue(taps().isEmpty, "The tap is gone")
        try crossDisplays("Accessibility taken away", with: automation) { shown }
        AccessibilityAccess.check = { AXIsProcessTrusted() }
        wait(2.3)
        XCTAssertEqual(taps().filter(\.isOn).count, 1, "The tap is back")
        try crossDisplays("Accessibility given back", with: automation) { shown }
        (automation.perDisplayColors, automation.perDisplaySizes) = (false, false)
        wait(0.1)
        XCTAssertTrue(taps().isEmpty)
    }

    /// The label follows through the tap, through the monitors once Accessibility is taken away, and through the tap again.
    func testBatteryLabelWithoutAccessibility() throws {
        defer { AccessibilityAccess.check = { AXIsProcessTrusted() } }
        let label = PointerBatteryLabel(), tap = MouseEventTap.shared
        label.show(50, redLevel: 20, position: .belowRight)
        defer { label.show(nil, redLevel: 20, position: .belowRight) }
        wait(0.1)
        let panel = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.level == .screenSaver && $0.frame.height < 100 })
        func followsThePointer() throws -> Bool {
            let here = try XCTUnwrap(CGEvent(source: nil)?.location), before = panel.frame.minX
            move(to: CGPoint(x: here.x + 24, y: here.y))
            wait(0.06)
            let moved = panel.frame.minX - before
            move(to: here)
            wait(0.06)
            return abs(moved - 24) < 1.5 && abs(panel.frame.minX - before) < 1.5
        }
        XCTAssertTrue(tap.isRunning)
        XCTAssertTrue(try followsThePointer(), "Through the tap")
        AccessibilityAccess.check = { false }
        tap.set("stress.rebuild", types: [.otherMouseDown], handler: { _, _ in .pass })
        XCTAssertFalse(tap.isRunning)
        wait(0.05)
        XCTAssertTrue(try followsThePointer(), "Through the monitors")
        AccessibilityAccess.check = { AXIsProcessTrusted() }
        wait(2.3)
        XCTAssertTrue(tap.isRunning)
        XCTAssertTrue(try followsThePointer(), "Through the tap again")
        tap.set("stress.rebuild", types: [.otherMouseDown], handler: nil)
    }

    /// A hook that changes moves only at times, switched on and off in the middle of a stream of them: no move is lost or doubled,
    /// each is changed exactly while the hook is on, and a hook that only watches hears every one.
    func testAHookThatComesAndGoes() throws {
        let tap = MouseEventTap.shared, downstream = try XCTUnwrap(Downstream())
        var heard = 0, answered = 0
        tap.set("stress.changes", types: [.mouseMoved], runsFirst: true, role: .answersAtTimes, isPaused: true) { _, event in
            answered += 1
            event.setIntegerValueField(.eventSourceUserData, value: 777)
            return .pass
        }
        tap.set("stress.watches", types: [.mouseMoved], role: .watches) { _, _ in heard += 1; return .pass }
        XCTAssertEqual(taps().filter { $0.waits && $0.isOn && $0.moves }.count, 0, "Nothing makes moves wait yet")
        wait(0.1)
        let done = DispatchSemaphore(value: 0)
        var switches: [(from: TimeInterval, to: TimeInterval, isOn: Bool)] = [(0, 0, false)]
        Thread.detachNewThread { Self.nudgePointer(rate: 1_000, seconds: 2); done.signal() }
        for step in 1...30 {
            wait(0.05)
            let start = ProcessInfo.processInfo.systemUptime
            tap.pause("stress.changes", step.isMultiple(of: 2))
            switches.append((start, ProcessInfo.processInfo.systemUptime, !step.isMultiple(of: 2)))
        }
        wait(1.2)
        _ = done.wait(timeout: .now() + 3)
        wait(0.1)
        tap.set("stress.changes", types: [], handler: nil)
        tap.set("stress.watches", types: [], handler: nil)
        downstream.stop()
        let moves = downstream.seen.filter { $0.type == .mouseMoved }
        // Judged a few milliseconds after each switch, since a move may be on its way during it.
        var wrong = 0
        for move in moves {
            guard let last = switches.last(where: { $0.from <= move.at }), move.at - last.to > 0.005 else { continue }
            if (move.mark == 777) != last.isOn { wrong += 1 }
        }
        Stress.report("moves.a hook that comes and goes", ["moves": Double(moves.count), "changed": Double(moves.filter { $0.mark == 777 }.count),
                                                            "answered": Double(answered), "heard": Double(heard), "wrong": Double(wrong),
                                                            "longest_switch_ms": switches.map { ($0.to - $0.from) * 1_000 }.max() ?? 0])
        XCTAssertGreaterThan(moves.count, 800)
        XCTAssertEqual(wrong, 0, "Each move was changed only while the hook was on")
        XCTAssertEqual(moves.filter { $0.mark == 777 }.count, answered, "Every move it answered went on")
        XCTAssertGreaterThanOrEqual(heard, moves.count, "The hook that watches missed none")
        XCTAssertLessThanOrEqual(heard - moves.count, switches.count, "It may hear one twice at a switch, when both taps have it")
    }

    /// A real zoom, in and out again twice: while it's up, moves and scrolls go to what it shows under the arrow, and before and after they
    /// go on as they came. It shows on the display the pointer is on for about a second each time.
    func testEventsGoToWhatTheZoomShows() throws {
        try XCTSkipUnless(ScreenRecordingAccess.isAllowed, "Needs Screen Recording")
        let zoom = MagicMouseZoom(defaults: Stress.defaults(self)), downstream = try XCTUnwrap(Downstream())
        (zoom.tapDetection, zoom.style, zoom.motion, zoom.scrollMoves) = (.pointerColors, .wholeScreen, .stays, true)
        (zoom.leavesNativeZoom, zoom.amount, zoom.animationLength, zoom.isOn) = (false, 1.5, 0.05, true)
        defer { zoom.isOn = false; downstream.stop() }
        func doubleTap() {
            let now = CACurrentMediaTime()
            for (fingers, after) in [(1, 0.0), (1, 0.05), (0, 0.1), (1, 0.2), (1, 0.25), (0, 0.3)] { zoom.touches.onFrame?(fingers, now + after, 1) }
        }
        func last(_ type: CGEventType) -> CGPoint? { downstream.seen.last { $0.type == type }?.location }
        func sent(_ offset: CGFloat, from start: CGPoint) throws -> CGFloat {
            move(to: CGPoint(x: start.x + offset, y: start.y))
            wait(0.05)
            return try XCTUnwrap(last(.mouseMoved)).x - start.x
        }
        wait(0.3)
        let start = try XCTUnwrap(CGEvent(source: nil)?.location), toLeft = start.x - (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.frame.minX ?? 0) > 200
        let step: CGFloat = toLeft ? -30 : 30
        defer { move(to: start) }
        for round in 1...2 {
            XCTAssertEqual(try sent(step, from: start), step, accuracy: 0.01, "Not zoomed yet, round \(round)")
            XCTAssertEqual(try sent(0, from: start), 0, accuracy: 0.01)
            XCTAssertNil(PointerSpot.arrow)
            report("before round \(round)", taps())
            doubleTap()
            wait(0.9)
            XCTAssertNotNil(zoom.shownArea, "It zoomed in")
            XCTAssertEqual(try sent(step, from: start), step / 1.5, accuracy: 0.6, "To what it shows there")
            XCTAssertEqual(try XCTUnwrap(PointerSpot.arrow).x, start.x + step, accuracy: 0.6, "The arrow itself is where the mouse put it")
            report("zoomed in round \(round)", taps())
            let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 4, wheel2: 0, wheel3: 0))
            let arrow = CGPoint(x: start.x + step, y: start.y)
            scroll.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            scroll.location = arrow
            scroll.post(tap: .cghidEventTap)
            // A touch right after a scroll isn't a tap.
            wait(0.2)
            Stress.report("zoom.scroll round \(round)", ["x_sent_on": Double((last(.scrollWheel)?.x ?? 0) - start.x)])
            doubleTap()
            wait(0.4)
            XCTAssertNil(zoom.shownArea, "It zoomed out")
            XCTAssertEqual(try sent(0, from: start), 0, accuracy: 0.01, "As it came, from the first move on")
            XCTAssertNil(PointerSpot.arrow)
            wait(0.05)
            report("after round \(round)", taps())
        }
    }

    private func report(_ name: String, _ taps: [(waits: Bool, isOn: Bool, moves: Bool)]) {
        Stress.report("zoom.taps \(name)", ["moves_wait": Double(taps.filter { $0.waits && $0.isOn }.count), "moves_heard": Double(taps.filter { !$0.waits && $0.isOn }.count)])
    }

    // MARK: Waiting

    /// How long a move takes to get past this app while its main thread is busy 8 ms of every 10, as when a page opens: what
    /// someone moving the mouse feels.
    func testHowLongMovesWait() throws {
        try measureWait("nothing on") {}
        let hover = HoverFocus(defaults: Stress.defaults(self))
        hover.delay = 1
        hover.isOn = true
        try measureWait("hover focus") { hover.isOn = false }
        let zoom = MagicMouseZoom(defaults: Stress.defaults(self))
        (zoom.tapDetection, zoom.style, zoom.motion, zoom.isOn) = (.pointerColors, .wholeScreen, .stays, true)
        try measureWait("Smart zoom on, not zoomed") { zoom.isOn = false }
    }

    private func measureWait(_ name: String, then finish: () -> Void) throws {
        let downstream = try XCTUnwrap(Downstream())
        defer { finish(); downstream.stop(); wait(0.1) }
        wait(0.1)
        nonisolated(unsafe) var sent: [TimeInterval] = []
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let source = CGEventSource(stateID: .hidSystemState)
            for step in 0..<400 {
                guard let here = CGEvent(source: nil)?.location, let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                    mouseCursorPosition: CGPoint(x: here.x + (step.isMultiple(of: 2) ? 1 : -1), y: here.y), mouseButton: .left) else { continue }
                move.setIntegerValueField(.eventSourceUserData, value: Int64(step) + 1_000)
                sent.append(ProcessInfo.processInfo.systemUptime)
                move.post(tap: .cghidEventTap)
                Thread.sleep(forTimeInterval: 0.004)
            }
            done.signal()
        }
        while done.wait(timeout: .now()) == .timedOut {
            let busy = ProcessInfo.processInfo.systemUptime + 0.008
            while ProcessInfo.processInfo.systemUptime < busy {}
            wait(0.002)
        }
        wait(0.1)
        let waits = downstream.seen.compactMap { seen in
            sent.indices.contains(Int(seen.mark) - 1_000) ? (seen.at - sent[Int(seen.mark) - 1_000]) * 1_000 : nil
        }.sorted()
        XCTAssertGreaterThan(waits.count, 300)
        Stress.report("moves.wait, \(name)", ["moves": Double(waits.count), "p50_ms": waits[waits.count / 2], "p90_ms": waits[waits.count * 9 / 10], "longest_ms": waits[waits.count - 1]])
    }
}
