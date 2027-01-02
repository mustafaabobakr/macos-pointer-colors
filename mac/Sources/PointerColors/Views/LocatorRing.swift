import AppKit
import QuartzCore
import SwiftUI

/// The preview's ring, played by Core Animation like the real one (PointerLocator).
///
/// Drawn in SwiftUI, every frame sent SwiftUI through the page again, 120 times a second, also while its
/// rows were hidden and after the window closed: 14 to 18% of a processor core in the app for as long as it ran. Core Animation takes nothing from the app between changes.
struct LocatorRing: NSViewRepresentable {
    let look: LocatorLook
    let pair: PointerPair
    let pointerScale: Double
    let reduceMotion: Bool

    func makeNSView(context: Context) -> LocatorRingView { LocatorRingView() }

    func updateNSView(_ view: LocatorRingView, context: Context) {
        view.show(look, pair: pair, pointerScale: pointerScale, reduceMotion: reduceMotion)
    }
}

final class LocatorRingView: NSView {
    static let animationKey = "close"

    /// What the ring closes between, to tell when it has to be made again.
    private struct Shape: Equatable {
        var look: LocatorLook
        var pointerScale: Double
        var reduceMotion: Bool
        var size: CGSize
    }

    /// The outline under the fill, each a ring of its own.
    private let edge = CAShapeLayer()
    private let line = CAShapeLayer()
    private var shape: Shape?
    /// When the ring first played with this look. It keeps time with it through a new size, as if nothing happened.
    private var startedAt: CFTimeInterval = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for ring in [edge, line] {
            ring.fillColor = nil
            // Nothing shows between plays.
            ring.opacity = 0
            layer?.addSublayer(ring)
        }
    }

    required init?(coder: NSCoder) { nil }

    /// Only a picture: clicks and scrolls go to the page.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard var shape, shape.size != bounds.size else { return }
        shape.size = bounds.size
        play(shape)
    }

    func show(_ look: LocatorLook, pair: PointerPair, pointerScale: Double, reduceMotion: Bool) {
        withoutAnimation {
            edge.strokeColor = pair.outline.cgColor(alpha: 1)
            line.strokeColor = pair.fill.cgColor(alpha: 1)
            edge.lineWidth = look.outlineWidth
            line.lineWidth = look.fillWidth
        }
        let next = Shape(look: look, pointerScale: pointerScale, reduceMotion: reduceMotion, size: bounds.size)
        guard next != shape else { return }
        if next.look != shape?.look { startedAt = CACurrentMediaTime() }
        play(next)
    }

    private func play(_ next: Shape) {
        shape = next
        let start = circle(next.look.startRadius(pointerScale: next.pointerScale, reduceMotion: next.reduceMotion))
        let end = circle(next.look.endRadius(pointerScale: next.pointerScale))
        withoutAnimation {
            for ring in [edge, line] {
                ring.frame = bounds
                ring.add(closing(from: start, to: end, duration: next.look.duration), forKey: Self.animationKey)
            }
        }
    }

    /// The ring shrinks onto the pointer, easing out, and fades over the last quarter; then a rest, over and over.
    private func closing(from start: CGPath, to end: CGPath, duration: Double) -> CAAnimationGroup {
        let path = CABasicAnimation(keyPath: "path")
        (path.fromValue, path.toValue, path.duration) = (start, end, duration)
        let (first, second) = LocatorLook.closingCurve
        path.timingFunction = CAMediaTimingFunction(controlPoints: Float(first.x), Float(first.y), Float(second.x), Float(second.y))
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        (fade.values, fade.keyTimes, fade.duration) = ([1, 1, 0], [0, NSNumber(value: LocatorLook.fadeStart), 1], duration)
        let group = CAAnimationGroup()
        group.animations = [path, fade]
        group.duration = duration + LocatorPreview.rest
        group.repeatCount = .infinity
        group.beginTime = startedAt
        // Kept while the window is closed or the page is out of sight.
        group.isRemovedOnCompletion = false
        return group
    }

    private func circle(_ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: bounds.midX - radius, y: bounds.midY - radius, width: radius * 2, height: radius * 2), transform: nil)
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
