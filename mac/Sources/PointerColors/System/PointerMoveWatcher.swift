import AppKit
import os

/// Hears every mouse move on a thread of its own, and wakes the main thread only for one it has to look at: the pointer left
/// the display it was on, or it's time to look for the app under it again.
///
/// A pair or size for each display or app has to follow the pointer all the time, and nearly every move changes nothing.
/// AppKit's event monitors woke the main thread for each one. This needs Accessibility, like any event tap; `isRunning`
/// says whether macOS allowed it and still does.
@MainActor
final class PointerMoveWatcher {
    /// Which moves matter. Shared by both threads.
    let filter: PointerMoveFilter
    private let listener: Listener

    /// Calls `onMove` on the main thread for a move that gets through the filter. Nil when macOS doesn't allow the tap.
    init?(filter: PointerMoveFilter, onMove: @escaping @MainActor () -> Void) {
        guard AccessibilityAccess.isAllowed, let listener = Listener(filter: filter, onMove: onMove) else { return nil }
        self.filter = filter
        self.listener = listener
        listener.start()
    }

    deinit { listener.stop() }

    /// False once macOS has switched the tap off for good, as when Accessibility is taken away.
    var isRunning: Bool { AccessibilityAccess.isAllowed && CGEvent.tapIsEnabled(tap: listener.port) }

    nonisolated private static let events: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]

    /// The tap and its thread. Everything in it is set before the thread starts.
    private final class Listener: @unchecked Sendable {
        private(set) var port: CFMachPort!
        private let filter: PointerMoveFilter
        private let onMove: @MainActor () -> Void
        private let loop = OSAllocatedUnfairLock<CFRunLoop?>(uncheckedState: nil)
        private let isStopped = OSAllocatedUnfairLock(initialState: false)

        init?(filter: PointerMoveFilter, onMove: @escaping @MainActor () -> Void) {
            self.filter = filter
            self.onMove = onMove
            let mask = PointerMoveWatcher.events.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
            guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
                                               callback: Self.callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
            self.port = port
        }

        /// The thread keeps the listener until `stop`, so the tap's callback never finds it gone.
        func start() {
            let thread = Thread { [self] in
                guard let source = CFMachPortCreateRunLoopSource(nil, port, 0), let current = CFRunLoopGetCurrent() else { return }
                CFRunLoopAddSource(current, source, .commonModes)
                loop.withLockUnchecked { $0 = current }
                // Without a tap left to hear there's nothing to wait for, whoever ended it.
                while !isStopped.withLock({ $0 }), CFRunLoopRunInMode(.defaultMode, 60, false) != .finished {}
                CFRunLoopRemoveSource(current, source, .commonModes)
            }
            thread.name = "PointerColors.pointer-moves"
            thread.qualityOfService = .userInteractive
            thread.start()
        }

        func stop() {
            isStopped.withLock { $0 = true }
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
            loop.withLockUnchecked { $0.map(CFRunLoopStop) }
        }

        private static let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return nil }
            Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue().heard(type, event)
            return Unmanaged.passUnretained(event)
        }

        private func heard(_ type: CGEventType, _ event: CGEvent) {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if !isStopped.withLock({ $0 }) { CGEvent.tapEnable(tap: port, enable: true) }
                return
            }
            guard filter.letsThrough(event.location, at: ProcessInfo.processInfo.systemUptime) else { return }
            DispatchQueue.main.async { [self] in
                MainActor.assumeIsolated {
                    filter.lookStarts()
                    if !isStopped.withLock({ $0 }) { onMove() }
                }
            }
        }
    }
}

/// Which mouse moves the main thread has to look at.
final class PointerMoveFilter: Sendable {
    private struct State {
        /// The display the pointer was last seen on, in event coordinates. Nil until it's known: every move gets through then.
        var display: CGRect?
        /// The app under the pointer matters too, so moves get through at least this often. Nil when it doesn't.
        var interval: TimeInterval?
        var lastLook: TimeInterval = 0
        var lastMove: TimeInterval = 0
        /// A move got through and the main thread hasn't looked yet. It'll look at where the pointer is then, so the moves until
        /// then needn't wake it again.
        var isWaiting = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// The display the pointer is on, in event coordinates (from the main display's top left).
    func setDisplay(_ frame: CGRect?) { state.withLock { $0.display = frame } }

    /// How often to look for the app under the pointer while it moves; nil for never.
    func setInterval(_ interval: TimeInterval?) { state.withLock { $0.interval = interval } }

    /// The app under the pointer was just looked for.
    func looked(at time: TimeInterval) { state.withLock { $0.lastLook = time } }

    /// Seconds since the last move.
    func quiet(at time: TimeInterval) -> TimeInterval { state.withLock { time - $0.lastMove } }

    /// The main thread is about to look, so the next move that matters has to wake it again.
    func lookStarts() { state.withLock { $0.isWaiting = false } }

    /// Whether the main thread has to look at a move to `point`.
    func letsThrough(_ point: CGPoint, at time: TimeInterval) -> Bool {
        state.withLock { state in
            state.lastMove = time
            guard !state.isWaiting else { return false }
            let isHome = state.display?.contains(point) ?? false
            let isDue = state.interval.map { time - state.lastLook >= $0 } ?? false
            guard !isHome || isDue else { return false }
            state.isWaiting = true
            return true
        }
    }
}
