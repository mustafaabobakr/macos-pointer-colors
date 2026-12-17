import Foundation

/// How far Smart zoom has grown, from 0 (not zoomed) to 1 (fully zoomed), moving toward `target`
/// at a steady pace that takes `length` seconds end to end.
struct ZoomAnimation {
    var length: TimeInterval
    /// 1 while zooming in or zoomed, 0 while zooming out.
    var target = 0.0 {
        didSet {
            guard target != oldValue else { return }
            startValue = currentEased(for: oldValue)
            startProgress = progress
        }
    }
    private(set) var progress = 0.0
    private var startValue = 0.0
    private var startProgress = 0.0

    var isFinished: Bool { progress == target }

    /// Cubic ease-out in both directions so both zooming in and zooming out start quickly and settle
    /// gently into their target without slamming into 1× at peak velocity.
    var eased: Double { currentEased(for: target) }

    private func currentEased(for goal: Double) -> Double {
        let span = abs(goal - startProgress)
        guard span > 1e-9 else { return goal }
        let t = min(max(abs(progress - startProgress) / span, 0), 1)
        let curve = 1 - pow(1 - t, 3)
        return startValue + (goal - startValue) * curve
    }

    mutating func advance(by seconds: TimeInterval) {
        guard length > 0 else {
            progress = target
            startValue = target
            startProgress = target
            return
        }
        let step = seconds / length
        progress = target > progress ? min(target, progress + step) : max(target, progress - step)
    }
}
