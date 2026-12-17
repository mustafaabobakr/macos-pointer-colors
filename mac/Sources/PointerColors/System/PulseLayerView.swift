import AppKit
import QuartzCore

/// Click pulses and the long-press ring on one display, as Core Animation layers.
///
/// Each pulse is a shape layer with its grow-and-fade animation handed to Core Animation, which
/// plays it without the app drawing a single frame. Redrawing a full-display picture for every
/// frame of a pulse is what made clicks stutter: each frame had to be handed over from the main
/// thread, holding up the mouse events behind it.
@MainActor
final class PulseLayerView: NSView {
    /// The long-press ring (its outline and its color) while it's shown, and whether it is
    /// waiting to appear.
    private var holdLayers: [CAShapeLayer] = []
    private var pendingHold: DispatchWorkItem?
    private var lastHoldPoint: CGPoint?

    /// A long-press ring is currently shown or waiting to appear.
    var hasActiveHold: Bool { !holdLayers.isEmpty || pendingHold != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // The Bokeh squares come into focus through a Core Image blur on their layers.
        layerUsesCoreImageFilters = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { nil }

    /// Sends out a pulse at `point`, in this view's coordinates (origin bottom left).
    func pulse(at point: CGPoint, style: HighlightStyle) {
        switch style.pulseStyle {
        case .ring: addRing(at: point, style: style)
        case .ripple: (0..<style.rippleWaves).forEach { addRippleWave($0, at: point, style: style) }
        case .frost:
            guard let layer else { return }
            FrostBurstLayers(style: style).add(to: layer, at: point, flash: style.frostFlash, shards: style.frostShards)
        case .bokeh:
            guard let layer else { return }
            BokehBurstLayers(style: style).add(to: layer, at: point)
        }
    }

    /// Shows the long-press ring at `point` if the press lasts past a click.
    func beginHold(at point: CGPoint, style: HighlightStyle) {
        endHold(fadeOut: false)
        let work = DispatchWorkItem { [weak self] in self?.showHold(at: point, style: style) }
        pendingHold = work
        DispatchQueue.main.asyncAfter(deadline: .now() + style.holdDelay, execute: work)
    }

    /// Keeps the ring under the pointer while the button is held. Returns true when a layer moved.
    @discardableResult
    func moveHold(to point: CGPoint) -> Bool {
        guard !holdLayers.isEmpty, lastHoldPoint != point else { return false }
        lastHoldPoint = point
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        holdLayers.forEach { $0.position = point }
        CATransaction.commit()
        return true
    }

    /// The button came up. A ring that was showing fades; a press too short for one shows nothing.
    /// True when it was a long press, so the caller sends out the release pulse.
    @discardableResult
    func endHold(fadeOut: Bool = true) -> Bool {
        pendingHold?.cancel()
        pendingHold = nil
        let rings = holdLayers
        guard !rings.isEmpty else { return false }
        holdLayers = []
        lastHoldPoint = nil
        for ring in rings {
            guard fadeOut else { ring.removeFromSuperlayer(); continue }
            animate(ring, key: "opacity", from: ring.presentation()?.opacity ?? 1, to: 0, duration: Hold.release) {
                ring.removeFromSuperlayer()
            }
        }
        return fadeOut
    }

    // MARK: Layers

    private func addRing(at point: CGPoint, style: HighlightStyle) {
        let base = baseDiameter(style)
        for (ring, _) in outlinedCircles(at: point, style: style, lineWidth: style.pulseLineWidth) {
            animate(ring, duration: style.pulseDuration, timing: .easeOut, changes: [
                ("path", circle(Pulse.startSide), circle(base * style.pulseGrowth)),
                ("opacity", style.pulseOpacity, 0),
            ])
        }
    }

    /// One of the waves, each leaving a little after the one before.
    private func addRippleWave(_ index: Int, at point: CGPoint, style: HighlightStyle) {
        let base = baseDiameter(style)
        for (wave, extra) in outlinedCircles(at: point, style: style, lineWidth: style.rippleLineWidth) {
            wave.opacity = 0
            animate(wave, duration: style.rippleWaveLength, delay: style.rippleDelay(index), timing: .easeOut, changes: [
                ("path", circle(Pulse.startSide), circle(base * style.rippleGrowth)),
                ("lineWidth", style.rippleLineWidth + extra, style.rippleEndLineWidth + extra),
                ("opacity", style.rippleOpacity, 0),
            ])
        }
    }

    private func showHold(at point: CGPoint, style: HighlightStyle) {
        pendingHold = nil
        let side = baseDiameter(style) * style.holdSize
        let rings = outlinedCircles(at: point, style: style, lineWidth: style.holdLineWidth).map(\.shape)
        rings.forEach { $0.path = circle(side) }
        rings.last?.fillColor = style.pulseColor.cgColor(alpha: style.holdFill)
        holdLayers = rings
        lastHoldPoint = point
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.6
        grow.toValue = 1
        grow.duration = Hold.grow
        for ring in rings {
            ring.add(grow, forKey: "grow")
            if style.holdBreathes { ring.add(Self.breathing(), forKey: "breathe") }
        }
    }

    /// The held ring grows a little and back, over and over, after it has grown in.
    private static func breathing() -> CABasicAnimation {
        let breathe = CABasicAnimation(keyPath: "transform.scale")
        breathe.fromValue = 1
        breathe.toValue = 1.04
        breathe.duration = 0.6
        breathe.beginTime = CACurrentMediaTime() + Hold.grow
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        return breathe
    }

    /// A pulse line in both of the pair's colors, as the laser has: the dark outline a little wider
    /// behind, when it's on, then the pulse color. Each comes with how much wider than `lineWidth` it is.
    private func outlinedCircles(at point: CGPoint, style: HighlightStyle,
                                 lineWidth: CGFloat) -> [(shape: CAShapeLayer, extra: Double)] {
        let outline = style.pulseOutline.map { [($0, style.pulseOutlineExtra)] } ?? []
        return (outline + [(style.pulseColor, 0)]).map { color, extra in
            (circleLayer(at: point, color: color, lineWidth: lineWidth + extra), extra)
        }
    }

    /// A circle layer centred on `point`; its path is drawn around the layer's own origin.
    private func circleLayer(at point: CGPoint, color: RGBA, lineWidth: CGFloat) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.position = point
        shape.fillColor = nil
        shape.strokeColor = color.cgColor(alpha: 1)
        shape.lineWidth = lineWidth
        layer?.addSublayer(shape)
        return shape
    }

    private func circle(_ side: Double) -> CGPath {
        CGPath(ellipseIn: CGRect(x: -side / 2, y: -side / 2, width: side, height: side), transform: nil)
    }

    private func baseDiameter(_ style: HighlightStyle) -> Double {
        44 * style.pointerScale * style.pulseSize
    }

    /// Runs several property animations together, holds the end state, then removes the layer.
    private func animate(_ shape: CAShapeLayer, duration: Double, delay: Double = 0,
                         timing: CAMediaTimingFunctionName, changes: [(String, Any, Any)]) {
        let group = CAAnimationGroup()
        group.animations = changes.map { key, from, to in
            let step = CABasicAnimation(keyPath: key)
            step.fromValue = from
            step.toValue = to
            return step
        }
        group.duration = duration
        group.beginTime = CACurrentMediaTime() + delay
        group.timingFunction = CAMediaTimingFunction(name: timing)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { shape.removeFromSuperlayer() }
        shape.add(group, forKey: "pulse")
        CATransaction.commit()
    }

    private func animate(_ shape: CAShapeLayer, key: String, from: Float, to: Float, duration: Double,
                         completion: @escaping () -> Void) {
        let step = CABasicAnimation(keyPath: key)
        step.fromValue = from
        step.toValue = to
        step.duration = duration
        step.fillMode = .forwards
        step.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        shape.add(step, forKey: key)
        CATransaction.commit()
    }
}

extension RGBA {
    func cgColor(alpha scale: Double) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha * scale)
    }
}
