import AppKit

/// Does things that can wait one at a time, in moments when nobody is touching the Mac, so none of them holds up a click or a scroll.
@MainActor
final class QuietMoments {
    static let shared = QuietMoments()

    private var waiting: [(id: UUID, work: () -> Void)] = []
    private var timer: Timer?
    /// Whether nobody has moved, clicked, scrolled or typed for a moment. Tests stand in for macOS here.
    var isQuiet: () -> Bool = {
        // Any kind of event; the type has no case of its own.
        guard let anything = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anything) > 0.25
    }

    /// Does `work` in a quiet moment after everything already waiting, unless `remove` takes it back first.
    func add(_ id: UUID, _ work: @escaping () -> Void) {
        remove(id)
        waiting.append((id, work))
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.doNext() }
        }
    }

    func remove(_ id: UUID) {
        waiting.removeAll { $0.id == id }
        stopWhenDone()
    }

    private func doNext() {
        guard isQuiet() else { return }
        if !waiting.isEmpty { waiting.removeFirst().work() }
        stopWhenDone()
    }

    private func stopWhenDone() {
        guard waiting.isEmpty else { return }
        timer?.invalidate()
        timer = nil
    }
}
