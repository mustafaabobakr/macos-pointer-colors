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
/// come through a second, listening tap, which nothing waits for.
@MainActor
@Observable
final class MouseEventTap {
    static let shared = MouseEventTap()

    /// What a feature wants done with an event.
    enum Verdict { case pass, drop }
    typealias Handler = (CGEventType, CGEvent) -> Verdict

    /// Accessibility is allowed, so the tap can run.
    private(set) var isTrusted = AXIsProcessTrusted()
    /// The tap is watching events.
    private(set) var isRunning = false

    /// Marks events this app posts, so its own features don't handle them again.
    nonisolated static let syntheticMarker: Int64 = 0x5043_4F4C

    private struct EventSlot {
        let handlers: [Handler]
        let copiesEvent: Bool
    }

    @ObservationIgnored private var handlers: [String: (types: [CGEventType], handle: Handler)] = [:]
    /// Hooks that change where an event is, run before the rest, so every feature sees the same spot.
    @ObservationIgnored private var firstIDs: Set<String> = []
    /// Pre-sorted dispatch table per event type, built in `rebuild()` so `handle(_:_:)` allocates nothing.
    @ObservationIgnored private var dispatchTable: [CGEventType: EventSlot] = [:]
    /// The event being handled as it came, before a hook that runs first moved it, as a zoom that
    /// stays put does: where the arrow is on screen. Nil when no such hook is on, or between events.
    @ObservationIgnored private(set) var unmoved: CGEvent?
    /// Hooks that never change or drop an event.
    @ObservationIgnored private var watchingIDs: Set<String> = []
    /// Hooks that have nothing to do for now.
    @ObservationIgnored private var pausedIDs: Set<String> = []
    @ObservationIgnored private var taps: [(port: CFMachPort, source: CFRunLoopSource, answers: Bool)] = []
    @ObservationIgnored private var trustTimer: Timer?

    private init() {}

    /// Starts handing `types` to `handler` under `id`, or stops with nil. A hook that `runsFirst` sees
    /// each event before the others, as one that moves the event must. One that `onlyWatches` always passes
    /// events on unchanged, and may get them just after the apps do.
    func set(_ id: String, types: [CGEventType], runsFirst: Bool = false, onlyWatches: Bool = false, handler: Handler?) {
        // Taking away a hook that isn't there changes nothing, so the tap stays as it is.
        guard handler != nil || handlers[id] != nil else { return }
        handlers[id] = handler.map { (types, $0) }
        if runsFirst, handler != nil { firstIDs.insert(id) } else { firstIDs.remove(id) }
        if onlyWatches, handler != nil { watchingIDs.insert(id) } else { watchingIDs.remove(id) }
        if handler == nil { pausedIDs.remove(id) }
        rebuild()
    }

    /// A paused hook that only watches may get nothing. Once every one of them is paused the listening tap is switched off, so
    /// mouse moves don't wake the app at all. Quick enough for every click, unlike `set`, which makes the taps again.
    func pause(_ id: String, _ isPaused: Bool) {
        guard isPaused != pausedIDs.contains(id) else { return }
        if isPaused { pausedIDs.insert(id) } else { pausedIDs.remove(id) }
        let listens = needsListening
        for tap in taps where !tap.answers { CGEvent.tapEnable(tap: tap.port, enable: listens) }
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
        isTrusted = AXIsProcessTrusted()
        guard isTrusted else { return waitForTrust() }
        stopWaitingForTrust()
        rebuildDispatchTable()
        let answered = Self.answeredTypes(of: handlers.map { ($0.value.types, watchingIDs.contains($0.key)) })
        let watched = Set(dispatchTable.keys).subtracting(answered)
        guard addTap(.defaultTap, for: answered), addTap(.listenOnly, for: watched) else {
            removeTap()
            return waitForTrust()
        }
        if !needsListening { taps.filter { !$0.answers }.forEach { CGEvent.tapEnable(tap: $0.port, enable: false) } }
        isRunning = true
    }

    private var needsListening: Bool {
        Self.needsListening(to: handlers.map { ($0.value.types, watchingIDs.contains($0.key), pausedIDs.contains($0.key)) })
    }

    /// Whether anyone is left for the listening tap to tell: a hook that isn't paused, watching a type that no hook answers.
    nonisolated static func needsListening(to hooks: [(types: [CGEventType], onlyWatches: Bool, isPaused: Bool)]) -> Bool {
        let answered = answeredTypes(of: hooks.map { ($0.types, $0.onlyWatches) })
        return hooks.contains { $0.onlyWatches && !$0.isPaused && !answered.isSuperset(of: $0.types) }
    }

    /// The types some hook may change or drop, so macOS has to wait for the answer.
    nonisolated static func answeredTypes(of hooks: [(types: [CGEventType], onlyWatches: Bool)]) -> Set<CGEventType> {
        Set(hooks.filter { !$0.onlyWatches }.flatMap(\.types))
    }

    /// False when macOS doesn't allow the tap. No types need no tap.
    private func addTap(_ options: CGEventTapOptions, for types: Set<CGEventType>) -> Bool {
        guard !types.isEmpty else { return true }
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: options,
                                           eventsOfInterest: mask, callback: Self.callback, userInfo: context),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        taps.append((port, source, options == .defaultTap))
        return true
    }

    private func rebuildDispatchTable() {
        var byType: [CGEventType: [(isFirst: Bool, handle: Handler)]] = [:]
        for (id, entry) in handlers {
            let isFirst = firstIDs.contains(id)
            for type in entry.types {
                byType[type, default: []].append((isFirst, entry.handle))
            }
        }
        dispatchTable = byType.mapValues { list in
            let ordered = list.sorted { $0.isFirst && !$1.isFirst }
            return EventSlot(handlers: ordered.map(\.handle), copiesEvent: ordered.first?.isFirst == true)
        }
    }

    /// Ends the taps for good. Only switching it off would leave it registered with macOS for as
    /// long as the app runs, one more with every rebuild.
    private func removeTap() {
        for (port, source, _) in taps {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        taps = []
        isRunning = false
        dispatchTable = [:]
    }

    private func waitForTrust() {
        guard trustTimer == nil else { return }
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // macOS can report the permission before a tap may be made; the notice offers a relaunch then.
                guard let self, AXIsProcessTrusted() else { return }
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

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Also sent when the app switches the listening tap off itself, which must stay off.
            let listens = needsListening
            for tap in taps where tap.answers || listens { CGEvent.tapEnable(tap: tap.port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.syntheticMarker else {
            return Unmanaged.passUnretained(event)
        }
        guard let slot = dispatchTable[type] else { return Unmanaged.passUnretained(event) }
        unmoved = slot.copiesEvent ? event.copy() : nil
        defer { unmoved = nil }
        // Every handler sees the event, so each keeps its own state right, even after one drops it.
        var shouldDrop = false
        for handler in slot.handlers {
            if handler(type, event) == .drop { shouldDrop = true }
        }
        return shouldDrop ? nil : Unmanaged.passUnretained(event)
    }
}
