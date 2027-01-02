import AppKit
import ApplicationServices
import Observation

/// One session event tap that features hook into to see, and drop, mouse events before apps get
/// them. Watching NSEvents can't stop an event; a tap can, and it needs Accessibility permission.
///
/// The tap exists only while some feature is on. Until Accessibility is allowed it checks every
/// two seconds, and starts the moment it is.
///
/// Every event waits for a tap that may drop it, and mouse moves visibly lag while macOS is busy (as it
/// fades the display's brightness when the Dock opens). So events that features only watch
/// come through a second, listening tap, which nothing waits for. And a feature that changes events only now
/// and then, as a zoom does while it's up, has its own through a third, switched on only for that time.
@MainActor
@Observable
final class MouseEventTap {
    static let shared = MouseEventTap()

    /// What a feature wants done with an event.
    enum Verdict { case pass, drop }
    typealias Handler = (CGEventType, CGEvent) -> Verdict

    /// Accessibility is allowed, so the tap can run.
    private(set) var isTrusted = AccessibilityAccess.isAllowed
    /// The tap is watching events.
    private(set) var isRunning = false

    /// Marks events this app posts, so its own features don't handle them again.
    nonisolated static let syntheticMarker: Int64 = 0x5043_4F4C

    private struct EventSlot {
        let handlers: [Handler]
        let copiesEvent: Bool
    }

    /// How a hook treats events.
    enum Role {
        /// May change or drop any event of its types.
        case answers
        /// As `answers`, but only at times: macOS waits for it only while it isn't paused.
        case answersAtTimes
        /// Always passes events on unchanged, and may get them just after the apps do.
        case watches
    }

    /// One of the taps with macOS: which hooks it's for, and whether it's switched on.
    private struct Tap {
        let port: CFMachPort
        let source: CFRunLoopSource
        let role: Role
    }

    @ObservationIgnored private var handlers: [String: (types: [CGEventType], handle: Handler)] = [:]
    /// Hooks that change where an event is, run before the rest, so every feature sees the same spot.
    @ObservationIgnored private var firstIDs: Set<String> = []
    /// Pre-sorted dispatch table per event type, built ahead so `handle(_:_:from:)` allocates nothing.
    @ObservationIgnored private var dispatchTable: [CGEventType: EventSlot] = [:]
    /// The same for the listening tap, whose events only hooks that watch get.
    @ObservationIgnored private var watchTable: [CGEventType: EventSlot] = [:]
    /// The types macOS waits for an answer to right now. The listening tap may get them too, and leaves them alone.
    @ObservationIgnored private var answeredNow: Set<CGEventType> = []
    @ObservationIgnored private var isListening = false
    /// The event being handled as it came, before a hook that runs first moved it, as a zoom that
    /// stays put does: where the arrow is on screen. Nil when no such hook is on, or between events.
    @ObservationIgnored private(set) var unmoved: CGEvent?
    @ObservationIgnored private var roles: [String: Role] = [:]
    /// Hooks that have nothing to do for now.
    @ObservationIgnored private var pausedIDs: Set<String> = []
    @ObservationIgnored private var taps: [Tap] = []
    @ObservationIgnored private var trustTimer: Timer?

    private init() {}

    /// Starts handing `types` to `handler` under `id`, or stops with nil. A hook that `runsFirst` sees
    /// each event before the others, as one that moves the event must. `isPaused` starts it paused.
    func set(_ id: String, types: [CGEventType], runsFirst: Bool = false, role: Role = .answers, isPaused: Bool = false, handler: Handler?) {
        // Taking away a hook that isn't there changes nothing, so the tap stays as it is.
        guard handler != nil || handlers[id] != nil else { return }
        handlers[id] = handler.map { (types, $0) }
        roles[id] = handler == nil ? nil : role
        if runsFirst, handler != nil { firstIDs.insert(id) } else { firstIDs.remove(id) }
        if handler == nil { pausedIDs.remove(id) } else if isPaused { pausedIDs.insert(id) }
        rebuild()
    }

    /// A paused hook that only watches may get nothing, and one that answers at times gets nothing. Once every hook of a tap is
    /// paused the tap is switched off, so its events don't wait for the app, or don't wake it at all. Quick enough for every click,
    /// unlike `set`, which makes the taps again.
    func pause(_ id: String, _ isPaused: Bool) {
        guard isPaused != pausedIDs.contains(id) else { return }
        if isPaused { pausedIDs.insert(id) } else { pausedIDs.remove(id) }
        // The taps' tables leave out a paused hook that answers; a paused one that watches stays in them.
        if roles[id] == .answersAtTimes, isRunning { rebuildDispatchTables() }
        switchTaps()
    }

    /// Shows the system prompt, then opens Privacy & Security › Accessibility.
    func requestAccess() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        isTrusted = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        guard !isTrusted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Tap

    private func rebuild() {
        removeTap()
        guard !handlers.isEmpty, !ScreenshotRenderer.isRendering else { return stopWaitingForTrust() }
        isTrusted = AccessibilityAccess.isAllowed
        guard isTrusted else { return waitForTrust() }
        stopWaitingForTrust()
        rebuildDispatchTables()
        let types = Self.tapTypes(for: hooks)
        guard [Role.answers, .answersAtTimes, .watches].allSatisfy({ addTap($0, for: types[$0] ?? []) }) else {
            removeTap()
            return waitForTrust()
        }
        switchTaps(isNew: true)
        isRunning = true
    }

    /// What the taps need to know about a hook.
    struct Hook {
        let types: [CGEventType]
        let role: Role
        var isPaused = false
    }

    private var hooks: [Hook] {
        handlers.map { Hook(types: $0.value.types, role: roles[$0.key] ?? .answers, isPaused: pausedIDs.contains($0.key)) }
    }

    /// The types each tap asks macOS for. One that a hook always answers comes through that tap alone, for every hook.
    nonisolated static func tapTypes(for hooks: [Hook]) -> [Role: Set<CGEventType>] {
        func types(_ role: Role) -> Set<CGEventType> { Set(hooks.filter { $0.role == role }.flatMap(\.types)) }
        let answered = types(.answers)
        return [.answers: answered, .answersAtTimes: types(.answersAtTimes).subtracting(answered), .watches: types(.watches).subtracting(answered)]
    }

    /// The types some hook may change or drop now, so macOS has to wait for the answer. A paused hook that answers at times
    /// makes nobody wait.
    nonisolated static func answeredTypes(of hooks: [Hook]) -> Set<CGEventType> {
        let types = tapTypes(for: hooks), isOn = hooks.contains { $0.role == .answersAtTimes && !$0.isPaused }
        return (types[.answers] ?? []).union(isOn ? types[.answersAtTimes] ?? [] : [])
    }

    /// Whether anyone is left for the listening tap to tell: a hook that isn't paused, watching a type that no hook answers now.
    nonisolated static func needsListening(to hooks: [Hook]) -> Bool {
        let answered = answeredTypes(of: hooks)
        return hooks.contains { $0.role == .watches && !$0.isPaused && !answered.isSuperset(of: $0.types) }
    }

    /// Switches on the taps someone needs now, then off the rest, so no move falls between two. A new tap starts on.
    private func switchTaps(isNew: Bool = false) {
        let hooks = hooks
        (answeredNow, isListening) = (Self.answeredTypes(of: hooks), Self.needsListening(to: hooks))
        let (on, off) = (taps.filter { isNeeded($0, by: hooks) }, taps.filter { !isNeeded($0, by: hooks) })
        if !isNew { on.forEach { CGEvent.tapEnable(tap: $0.port, enable: true) } }
        off.forEach { CGEvent.tapEnable(tap: $0.port, enable: false) }
    }

    private func isNeeded(_ tap: Tap, by hooks: [Hook]) -> Bool {
        switch tap.role {
        case .answers: true
        case .answersAtTimes: hooks.contains { $0.role == .answersAtTimes && !$0.isPaused }
        case .watches: Self.needsListening(to: hooks)
        }
    }

    /// False when macOS doesn't allow the tap. No types need no tap.
    private func addTap(_ role: Role, for types: Set<CGEventType>) -> Bool {
        guard !types.isEmpty else { return true }
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let listens = role == .watches
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: listens ? .listenOnly : .defaultTap,
                                           eventsOfInterest: mask, callback: listens ? Self.listeningCallback : Self.callback, userInfo: context),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        taps.append(Tap(port: port, source: source, role: role))
        return true
    }

    private func rebuildDispatchTables() {
        let active = handlers.filter { roles[$0.key] != .answersAtTimes || !pausedIDs.contains($0.key) }
        dispatchTable = table(of: active)
        watchTable = table(of: active.filter { roles[$0.key] == .watches })
    }

    private func table(of hooks: [String: (types: [CGEventType], handle: Handler)]) -> [CGEventType: EventSlot] {
        var byType: [CGEventType: [(isFirst: Bool, handle: Handler)]] = [:]
        for (id, entry) in hooks {
            let isFirst = firstIDs.contains(id)
            for type in entry.types {
                byType[type, default: []].append((isFirst, entry.handle))
            }
        }
        return byType.mapValues { list in
            let ordered = list.sorted { $0.isFirst && !$1.isFirst }
            return EventSlot(handlers: ordered.map(\.handle), copiesEvent: ordered.first?.isFirst == true)
        }
    }

    /// Ends the taps for good. Only switching it off would leave it registered with macOS for as
    /// long as the app runs, one more with every rebuild.
    private func removeTap() {
        for tap in taps {
            CGEvent.tapEnable(tap: tap.port, enable: false)
            CFMachPortInvalidate(tap.port)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), tap.source, .commonModes)
        }
        taps = []
        isRunning = false
        (dispatchTable, watchTable) = ([:], [:])
    }

    private func waitForTrust() {
        guard trustTimer == nil else { return }
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // macOS can report the permission before a tap may be made; the notice offers a relaunch then.
                guard let self, AccessibilityAccess.isAllowed else { return }
                self.isTrusted = true
                self.rebuild()
            }
        }
    }

    private func stopWaitingForTrust() {
        trustTimer?.invalidate()
        trustTimer = nil
    }

    /// Runs on the main run loop, where the tap's source is.
    private static let callback: CGEventTapCallBack = { _, type, event, context in
        guard let context else { return Unmanaged.passUnretained(event) }
        let tap = Unmanaged<MouseEventTap>.fromOpaque(context).takeUnretainedValue()
        return MainActor.assumeIsolated { tap.handle(type, event) }
    }

    /// The same for the listening tap, which answers nothing.
    private static let listeningCallback: CGEventTapCallBack = { _, type, event, context in
        guard let context else { return nil }
        let tap = Unmanaged<MouseEventTap>.fromOpaque(context).takeUnretainedValue()
        MainActor.assumeIsolated { tap.listen(type, event) }
        return Unmanaged.passUnretained(event)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard !wasSwitchedOff(type), !isOurs(event), let slot = dispatchTable[type] else { return Unmanaged.passUnretained(event) }
        return run(slot, type, event) ? nil : Unmanaged.passUnretained(event)
    }

    /// An event that hooks only watch. One that is answered now comes through the other tap as well, so it's left to that one. But
    /// with this tap off, what still arrives was on its way from before, and nobody else has it.
    private func listen(_ type: CGEventType, _ event: CGEvent) {
        guard !wasSwitchedOff(type), !isOurs(event), let slot = watchTable[type] else { return }
        guard !isListening || !answeredNow.contains(type) else { return }
        _ = run(slot, type, event)
    }

    /// macOS switched a tap off, or the app did, which it's told of the same way: back on with the ones needed now.
    private func wasSwitchedOff(_ type: CGEventType) -> Bool {
        guard type == .tapDisabledByTimeout || type == .tapDisabledByUserInput else { return false }
        let hooks = hooks
        for tap in taps where isNeeded(tap, by: hooks) { CGEvent.tapEnable(tap: tap.port, enable: true) }
        return true
    }

    private func isOurs(_ event: CGEvent) -> Bool { event.getIntegerValueField(.eventSourceUserData) == Self.syntheticMarker }

    /// Shows the event to every hook, so each keeps its own state right, even after one drops it. True when one did.
    private func run(_ slot: EventSlot, _ type: CGEventType, _ event: CGEvent) -> Bool {
        unmoved = slot.copiesEvent ? event.copy() : nil
        defer { unmoved = nil }
        var shouldDrop = false
        for handler in slot.handlers {
            if handler(type, event) == .drop { shouldDrop = true }
        }
        return shouldDrop
    }
}
