import AppKit
import Observation

/// Focuses the window under the pointer without bringing it to the front, once the pointer rests
/// on it for a moment. Holding a modifier key or a mouse button pauses it, and a window only takes
/// focus once each time the pointer enters it, so a click or ⌘-Tab elsewhere sticks.
@MainActor
@Observable
final class HoverFocus {
    var isOn: Bool { didSet { defaults.set(isOn, forKey: Key.on); update() } }

    /// Seconds the pointer must rest on a window before it takes focus, in hundredths.
    var delay: TimeInterval { didSet { delayChanged() } }
    /// The modifier keys that pause focusing while held.
    var pauseKeys: HoverPauseKeys {
        didSet { defaults.set(pauseKeys.rawValue, forKey: Key.pauseKeys); configureWorker() }
    }

    static let defaultDelay: TimeInterval = 0.12
    static let delayRange: ClosedRange<TimeInterval> = 0.05...1
    /// Every modifier key pauses focusing until changed.
    static let defaultPauseKeys = HoverPauseKeys.all

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let tap: MouseEventTap
    @ObservationIgnored private let worker = HoverFocusWorker()

    var isAvailable: Bool { WindowFocus.shared.isAvailable }

    /// KeyPath-binding subscript for individual modifier pause toggles.
    subscript(pauses key: HoverPauseKeys) -> Bool {
        get { pauseKeys.contains(key) }
        set { pauseKeys.set(key, newValue) }
    }

    init(defaults: UserDefaults = .standard, tap: MouseEventTap? = nil) {
        self.defaults = defaults
        self.tap = tap ?? .shared
        isOn = defaults.bool(forKey: Key.on)
        delay = Self.snapped((defaults.object(forKey: Key.delay) as? Double) ?? Self.defaultDelay)
        pauseKeys = (defaults.object(forKey: Key.pauseKeys) as? Int).map(HoverPauseKeys.init(saved:)) ?? Self.defaultPauseKeys
        configureWorker()
        update()
    }

    /// `seconds` in the slider's range, to the hundredth.
    static func snapped(_ seconds: TimeInterval) -> TimeInterval {
        (seconds.clamped(to: delayRange) * 100).rounded() / 100
    }

    /// Snaps the delay, then saves it. The snapping assignment runs this again, so it saves only
    /// once the value is already snapped, and never recurses further.
    private func delayChanged() {
        let snapped = Self.snapped(delay)
        guard delay == snapped else { delay = snapped; return }
        defaults.set(delay, forKey: Key.delay)
        configureWorker()
    }

    private func configureWorker() {
        worker.configure(delay: delay, pauseFlags: pauseKeys.flags)
    }

    private func update() {
        let on = isOn && isAvailable
        worker.setRunning(on)
        // A click or a key still waits until it's noted, as it may be about to change which window has focus. Moves come by the
        // hundred and only say where the pointer is, so nothing waits for those.
        tap.set(Key.on, types: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown],
                handler: on ? { [worker] _, event in
                    worker.observe(nil, at: event.timestamp)
                    return .pass
                } : nil)
        tap.set(Key.moves, types: [.mouseMoved], role: .watches,
                handler: on ? { [worker] _, event in
                    worker.observe(event.location, at: event.timestamp)
                    return .pass
                } : nil)
    }

    private enum Key {
        static let on = "hoverFocusOn"
        /// The event tap's name for the moves.
        static let moves = "hoverFocusMoves"
        static let delay = "hoverFocusDelay"
        static let pauseKeys = "hoverFocusPauseKeys"
    }
}

/// Does the window lookups and focusing off the main thread, which the event tap runs on: a slow
/// app's Accessibility answer must never hold up the mouse.
final class HoverFocusWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "PointerColors.hover-focus", qos: .userInitiated)
    private let lock = NSLock()
    private var point: CGPoint?
    private var movedAt: TimeInterval = 0
    /// The latest click or key press: when it happened, as events tell it, and when it was noted.
    private var ended: (event: CGEventTimestamp, noted: TimeInterval) = (0, 0)
    private var timer: DispatchSourceTimer?
    private var delay: TimeInterval = 0
    private var pauseFlags: CGEventFlags = []
    private var isRunning = false
    private var timerArmed = false
    // Worker-only state.
    private var entries = HoverEntries()
    private let query = WindowQuery()
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// A move to `point`, or with nil a click or key press, which ends the current entry. `time` is the event's own.
    func observe(_ point: CGPoint?, at time: CGEventTimestamp) {
        let action: (shouldArm: Bool, delay: TimeInterval)? = lock.withLock {
            let now = ProcessInfo.processInfo.systemUptime
            guard point == nil || !Self.isLate(time, after: ended.event, noted: now - ended.noted) else { return nil }
            self.point = point
            movedAt = now
            guard isRunning else { return nil }
            if point == nil {
                timerArmed = false
                ended = (time, now)
                return (false, 0)
            }
            guard !timerArmed else { return nil }
            timerArmed = true
            return (true, delay)
        }
        guard let action else { return }
        queue.async { [self] in
            if action.shouldArm {
                scheduleOneShot(after: action.delay)
            } else {
                timer?.schedule(deadline: .distantFuture, repeating: .never)
                entries.consume()
            }
        }
    }

    /// Whether a move from `time` happened before the last click or key press. Moves come a different way, so one can arrive just
    /// after a click that followed it, and must not start the visit that the click ended again.
    static func isLate(_ time: CGEventTimestamp, after click: CGEventTimestamp, noted ago: TimeInterval) -> Bool {
        time < click && ago < 0.1
    }

    /// The rest time and the keys that pause focusing, from Preferences.
    func configure(delay: TimeInterval, pauseFlags: CGEventFlags) {
        lock.withLock {
            self.delay = delay
            self.pauseFlags = pauseFlags
        }
    }

    func setRunning(_ running: Bool) {
        lock.withLock {
            isRunning = running
            timerArmed = false
        }
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            entries = HoverEntries()
            guard running else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.poll() }
            timer.schedule(deadline: .distantFuture, repeating: .never)
            self.timer = timer
            timer.resume()
        }
    }

    private func scheduleOneShot(after interval: TimeInterval) {
        let ms = max(Int((interval * 1000).rounded()), 10)
        timer?.schedule(deadline: .now() + .milliseconds(ms), repeating: .never, leeway: .milliseconds(10))
    }

    private func poll() {
        let (point, movedAt, delay, pauseFlags) = lock.withLock { (self.point, self.movedAt, self.delay, self.pauseFlags) }
        guard let point else {
            lock.withLock { timerArmed = false }
            return
        }
        let remaining = delay - (ProcessInfo.processInfo.systemUptime - movedAt)
        if remaining > 0.005 {
            scheduleOneShot(after: remaining)
            return
        }
        guard isIdle(pauseFlags) else {
            // A pausing modifier or mouse button is held; re-check briefly until released.
            scheduleOneShot(after: 0.06)
            return
        }
        lock.withLock { timerArmed = false }
        guard let window = WindowFocus.shared.window(at: point), window.pid != ownPID,
              entries.enter(window) else { return }
        // The entry is used up whatever happens, so focus is tried once per visit.
        entries.consume()
        guard query.canFocus(window, at: point), let focus = query.currentFocus(), focus != window,
              WindowFocus.shared.window(at: point) == window, isIdle(pauseFlags) else { return }
        _ = WindowFocus.shared.focus(window, from: focus)
    }

    /// No pausing modifier key or mouse button is down.
    private func isIdle(_ pauseFlags: CGEventFlags) -> Bool {
        guard CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: pauseFlags) else { return false }
        return !(0..<8).contains { CGEventSource.buttonState(.combinedSessionState, button: CGMouseButton(rawValue: $0)!) }
    }
}

/// The window the pointer is in, and whether its one focus attempt is still to come.
struct HoverEntries {
    private(set) var window: WindowFocus.Target?
    private var used = false

    /// The pointer is over `window`. True while this visit hasn't tried to focus it yet.
    mutating func enter(_ window: WindowFocus.Target) -> Bool {
        if window != self.window {
            self.window = window
            used = false
        }
        return !used
    }

    mutating func consume() { used = true }
}
