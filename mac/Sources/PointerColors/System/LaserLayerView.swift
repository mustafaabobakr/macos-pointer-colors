import AppKit
import QuartzCore

/// The laser dot and its drag trail on one display, as Core Animation layers.
///
/// Like the pulses (PulseLayerView), the dot is moved and its fade handed to Core Animation, so
/// following the pointer costs no drawing in the app. Drawn in SwiftUI, a display the pointer had
/// just reached had to start redrawing a full-display picture first, and the dot lagged behind.
@MainActor
final class LaserLayerView: NSView {
    /// The dot's layers, and the parts they were built from.
    private var dot: CALayer?
    private var dotLook: [LaserPart]?
    /// The part of the trail being drawn: its lines share one path.
    private var stroke: CALayer?
    private var strokePath = CGMutablePath()
    /// The line since the trail was last split, while it's drawn in two.
    private var recentPath = CGMutablePath()
    /// Points added since the trail was last split, or since it began.
    private var recentCount = 0
    /// The trail is long and still growing: each part's layer shows it up to where it was last split, and a layer in it the rest.
    private var isSplit = false
    private var lastPoint: CGPoint?
    /// Earlier parts of the same trail, drawn in another pair's colors before the pointer reached
    /// a display with its own pair. They fade together with the rest.
    private var earlierParts: [CALayer] = []
    private var strokeLook: [LaserPart]?
    /// The GoodNotes look's trail, one path per part, widths following the pointer's speed;
    /// nil for Classic, whose lines share `strokePath`.
    private var shape: LaserTrailShape?
    private var pace = LaserPace()
    private var lastShare = 1.0
    /// The part being drawn has come near this display. Until then it's only kept track of: giving the
    /// layers a path that shows nothing cost as much as drawing it, once per display at every move.
    private var isInReach = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { nil }

    // MARK: Dot

    /// Puts the dot at `point`, in this view's coordinates, and starts its fade over again.
    func moveDot(to point: CGPoint, style: HighlightStyle) {
        let dot = dotLayer(style)
        withoutAnimation { dot.position = point }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = style.dotFade
        dot.add(fade, forKey: "fade")
    }

    /// The pointer left this display: the dot goes at once. Returns true if an active fade was removed.
    @discardableResult
    func hideDot() -> Bool {
        guard let dot, dot.animation(forKey: "fade") != nil else { return false }
        dot.removeAnimation(forKey: "fade")
        return true
    }

    /// The dot, rebuilt when the laser's look, colors or size changed. It rests invisible; only its
    /// fade shows it.
    private func dotLayer(_ style: HighlightStyle) -> CALayer {
        let parts = style.laserDotParts
        if let dot, dotLook == parts { return dot }
        dot?.removeFromSuperlayer()
        let made = CALayer()
        made.opacity = 0
        for part in parts {
            let disc = CAShapeLayer()
            let width = part.width
            disc.path = CGPath(ellipseIn: CGRect(x: -width / 2, y: -width / 2, width: width, height: width),
                               transform: nil)
            disc.fillColor = part.color.cgColor(alpha: part.opacity)
            glow(disc, part)
            made.addSublayer(disc)
        }
        withoutAnimation { layer?.addSublayer(made) }
        (dot, dotLook) = (made, parts)
        return made
    }

    /// Gives a layer the part's glow: a shadow in its own color, centered under it.
    private func glow(_ shape: CAShapeLayer, _ part: LaserPart) {
        guard part.blur > 0 else { return }
        shape.shadowColor = part.color.cgColor(alpha: 1)
        shape.shadowRadius = part.blur
        shape.shadowOpacity = 1
        shape.shadowOffset = .zero
    }

    // MARK: Trail

    /// Starts a trail at `point`, reached at `time`.
    func startStroke(at point: CGPoint, style: HighlightStyle, time: TimeInterval = CACurrentMediaTime()) {
        finishStroke(style: style)
        pace = LaserPace()
        lastShare = pace.share(at: point, time: time)
        beginPart(at: point, style: style)
        extendStroke(to: point, style: style, minimum: 0, time: time)
    }

    /// The pair changed mid-trail, as when the pointer reaches another display: the trail goes
    /// on from its last point in the new colors, and what's drawn so far keeps its own.
    func restyleStroke(_ style: HighlightStyle) {
        guard let stroke, let lastPoint else { return }
        guard strokeLook != style.laserTrailParts else { return }
        joinStroke()
        earlierParts.append(stroke)
        beginPart(at: lastPoint, style: style)
    }

    private func beginPart(at point: CGPoint, style: HighlightStyle) {
        let parts = style.laserTrailParts
        let made = CALayer()
        made.opacity = Float(style.trailOpacity)
        let byPace = style.trailVariesWithSpeed
        for part in parts {
            let line = byPace ? ribbonLayer(part, opacity: part.opacity) : lineLayer(part, opacity: part.opacity)
            glow(line, part)
            made.addSublayer(line)
        }
        withoutAnimation { layer?.addSublayer(made) }
        stroke = made
        strokeLook = parts
        strokePath = CGMutablePath()
        strokePath.move(to: point)
        (recentCount, isSplit) = (0, false)
        lastPoint = point
        isInReach = false
        shape = byPace ? LaserTrailShape(parts: parts, points: [point], shares: [lastShare]) : nil
    }

    private func lineLayer(_ part: LaserPart, opacity: Double) -> CAShapeLayer {
        let line = CAShapeLayer()
        line.fillColor = nil
        line.strokeColor = part.color.cgColor(alpha: opacity)
        line.lineWidth = part.width
        line.lineCap = .round
        line.lineJoin = .round
        return line
    }

    private func ribbonLayer(_ part: LaserPart, opacity: Double) -> CAShapeLayer {
        let ribbon = CAShapeLayer()
        ribbon.fillColor = part.color.cgColor(alpha: opacity)
        ribbon.strokeColor = nil
        return ribbon
    }

    /// Changes how solid a part's layer is drawn.
    private func paint(_ layer: CAShapeLayer, _ part: LaserPart, opacity: Double) {
        let color = part.color.cgColor(alpha: opacity)
        if shape == nil { layer.strokeColor = color } else { layer.fillColor = color }
    }

    /// Adds a point to the trail, skipping ones too close to the last. Starts one if none is open.
    func extendStroke(to point: CGPoint, style: HighlightStyle, minimum: Double = 2.5,
                      time: TimeInterval = CACurrentMediaTime()) {
        guard let stroke, let lastPoint else { return startStroke(at: point, style: style, time: time) }
        guard minimum == 0 || hypot(lastPoint.x - point.x, lastPoint.y - point.y) >= minimum else { return }
        self.lastPoint = point
        lastShare = pace.share(at: point, time: time)
        shape?.add(point, share: lastShare)
        if shape == nil {
            strokePath.addLine(to: point)
            recentPath.addLine(to: point)
        }
        recentCount += 1
        isInReach = isInReach || reachesView(from: lastPoint, to: point)
        if isInReach { redraw(stroke) }
    }

    /// Draws the trail with its newest point. A path goes to the window server whole, so a long trail cost more with every point, up
    /// to a gigabyte of paths on their way. Every `splitLength` points, what's there by then is drawn once and only the stretch
    /// after it again and again. Where the two meet or cross, a few edge pixels can come out a shade apart; `joinStroke` ends that.
    private func redraw(_ stroke: CALayer) {
        if recentCount > Self.splitLength { split(stroke, at: shape?.split() ?? [strokePath.copy() ?? strokePath]) }
        let paths = isSplit ? shape?.pathsSinceSplit ?? [recentPath.copy() ?? recentPath] : wholePaths
        withoutAnimation {
            for (index, layer) in layers(of: stroke).enumerated() {
                let drawn = isSplit ? layer.sublayers?.first as? CAShapeLayer : layer
                drawn?.path = paths.count == 1 ? paths[0] : paths[index]
            }
        }
    }

    /// Points in the newest stretch before it joins the rest. Trails up to this long, most of them, are drawn whole all along.
    static let splitLength = 96

    private func layers(of stroke: CALayer) -> [CAShapeLayer] { (stroke.sublayers ?? []).compactMap { $0 as? CAShapeLayer } }

    /// The whole trail so far: one path per part, or the one that Classic's lines share.
    private var wholePaths: [CGPath] { shape?.paths ?? [strokePath.copy() ?? strokePath] }

    /// Shows `paths`, the trail up to now, in the parts' own layers, and the points to come in a layer in each. A part that's see-through
    /// is drawn solid and faded as one, so it isn't twice as strong where the two overlap.
    private func split(_ stroke: CALayer, at paths: [CGPath]) {
        withoutAnimation {
            for (index, (layer, part)) in zip(layers(of: stroke), strokeLook ?? []).enumerated() {
                layer.path = paths.count == 1 ? paths[0] : paths[index]
                if !isSplit {
                    layer.addSublayer(shape == nil ? lineLayer(part, opacity: 1) : ribbonLayer(part, opacity: 1))
                    layer.opacity = Float(part.opacity)
                    paint(layer, part, opacity: 1)
                }
            }
        }
        (recentCount, isSplit) = (0, true)
        recentPath = CGMutablePath()
        if let lastPoint { recentPath.move(to: lastPoint) }
    }

    /// Draws the trail whole again, as one shape for each part. Once it's done growing, before a screenshot of it or its fade.
    func joinStroke() {
        guard isSplit, let stroke else { return }
        isSplit = false
        let paths = wholePaths
        withoutAnimation {
            for (index, (layer, part)) in zip(layers(of: stroke), strokeLook ?? []).enumerated() {
                layer.sublayers = nil
                layer.opacity = 1
                paint(layer, part, opacity: part.opacity)
                layer.path = paths.count == 1 ? paths[0] : paths[index]
            }
        }
    }

    /// Whether a line between the points could show anything here, its width and glow included. A
    /// glow fades out within three times its radius.
    private func reachesView(from start: CGPoint, to end: CGPoint) -> Bool {
        let reach = (strokeLook ?? []).map { $0.width / 2 + $0.blur * 3 }.max() ?? 0
        let line = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        return line.insetBy(dx: -reach - 1, dy: -reach - 1).intersects(bounds)
    }

    /// The button came up: the trail stays for the style's hold, fades by the end of its
    /// `trailFade`, then goes.
    func finishStroke(style: HighlightStyle) {
        guard let stroke else { return }
        joinStroke()
        let parts = earlierParts + [stroke]
        (self.stroke, lastPoint, earlierParts, shape) = (nil, nil, [], nil)
        parts.forEach { fadeOut($0, style: style) }
    }

    private func fadeOut(_ done: CALayer, style: HighlightStyle) {
        let fade = max(style.trailFade, 0.01)
        let out = CAKeyframeAnimation(keyPath: "opacity")
        out.values = [done.opacity, done.opacity, 0]
        out.keyTimes = [0, NSNumber(value: style.trailHold / fade), 1]
        out.duration = fade
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { done.removeFromSuperlayer() }
        done.opacity = 0
        done.add(out, forKey: "fade")
        CATransaction.commit()
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
