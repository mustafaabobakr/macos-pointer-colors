import CoreGraphics
import Foundation

/// How wide a GoodNotes trail is at each point, from how fast the pointer is moving: thick while
/// it moves slowly, thin on a quick flick, as GoodNotes draws its laser.
struct LaserPace {
    /// Fitted to GoodNotes on a 1:1 display, edge to edge of the red line: about 14pt at a crawl,
    /// 12 at 185 pt/s, 8 at 750 and under 4 at 8000. The widest line is the part's own size.
    static func width(speed: Double) -> Double {
        max(15.4 - 3.6 * log(1 + max(speed, 0) / 100), 3.3)
    }

    /// The share of the widest line at `speed`, from about 0.2 to 1: even a flick keeps a white core.
    static func share(speed: Double) -> Double { width(speed: speed) / width(speed: 0) }

    /// Speed is measured over the latest this-much of the movement, so uneven event timing doesn't
    /// make the width jitter from point to point.
    private static let window: TimeInterval = 0.03

    private var recent: [(point: CGPoint, time: TimeInterval)] = []

    /// The share of the widest line for a point reached at `time`.
    mutating func share(at point: CGPoint, time: TimeInterval) -> Double {
        recent.append((point, time))
        while recent.count > 2, time - recent[1].time >= Self.window { recent.removeFirst() }
        return Self.share(speed: speed)
    }

    /// Distance over time across the recent points; 0 until there are two.
    private var speed: Double {
        guard let first = recent.first, let last = recent.last, last.time > first.time else { return 0 }
        let distance = zip(recent, recent.dropFirst()).reduce(0.0) { sum, step in
            sum + hypot(step.1.point.x - step.0.point.x, step.1.point.y - step.0.point.y)
        }
        return distance / (last.time - first.time)
    }
}

/// A GoodNotes trail's shape, one path per layer size. Each point's width is the average of the
/// pace's widths within `reach` points of travel on either side, so thick and thin parts blend
/// into each other without lagging behind the pointer. Points that far behind the newest one are
/// settled into fixed ribbons; only the stretch after them is redrawn as the trail grows. A long trail is
/// drawn in two parts, all of it up to some settled point and the stretch since, so only the short one is drawn again
/// at every point.
final class LaserTrailShape {
    /// Matched by eye against GoodNotes on a recorded stroke: shorter left steps where thin met
    /// thick, longer spread thickness into the thin part before a slow corner.
    static let reach = 20.0

    private let sizes: [Double]
    private let rims: [Double]
    private var points: [CGPoint] = []
    private var shares: [Double] = []
    /// Distance along the trail to each point.
    private var along: [Double] = []
    private let settled: [LaserRibbon]
    private var settledCount = 0
    /// The settled points since `split`, going on from the point it ended on; nil until the first.
    private var recent: [LaserRibbon]?
    /// The paths through the points so far, until another is added.
    private var drawnPaths: [CGPath]?

    /// `rims` add width to each size that doesn't thin with speed; none when left out.
    init(sizes: [Double], rims: [Double] = []) {
        self.sizes = sizes
        self.rims = sizes.indices.map { rims.indices.contains($0) ? rims[$0] : 0 }
        settled = sizes.map { _ in LaserRibbon() }
    }

    /// One path per size through every point added. Put together when asked for rather than at each
    /// point, since a display the trail hasn't reached never shows it.
    var paths: [CGPath] {
        if let drawnPaths { return drawnPaths }
        let made = makePaths()
        drawnPaths = made
        return made
    }

    /// A shape for laser parts: each part's size thins with speed, its rim doesn't.
    convenience init(parts: [LaserPart], points: [CGPoint] = [], shares: [Double] = []) {
        self.init(sizes: parts.map(\.size), rims: parts.map(\.rim), points: points, shares: shares)
    }

    /// A shape through all of `points` at once, as for a picture of a finished trail.
    convenience init(sizes: [Double], rims: [Double] = [], points: [CGPoint], shares: [Double]) {
        self.init(sizes: sizes, rims: rims)
        for (point, share) in zip(points, shares) { add(point, share: share) }
    }

    func add(_ point: CGPoint, share: Double) {
        let step = points.last.map { hypot(point.x - $0.x, point.y - $0.y) } ?? 0
        along.append((along.last ?? 0) + step)
        points.append(point)
        shares.append(share)
        settle()
        drawnPaths = nil
    }

    /// Parts the trail at its last settled point: one path per size for everything up to there. `pathsSinceSplit` has the rest.
    func split() -> [CGPath] {
        guard settledCount > 0 else { return sizes.map { _ in CGMutablePath() } }
        recent = ribbons(from: settledCount - 1)
        return settled.map { $0.path.copy() ?? $0.path }
    }

    /// One path per size from where the trail was last split to its newest point.
    var pathsSinceSplit: [CGPath] {
        guard let recent else { return paths }
        // The disc the newest stretch goes on from is drawn already, in the rest of the trail or in `recent`.
        return joined(recent, ribbons(from: settledCount - 1))
    }

    private func makePaths() -> [CGPath] {
        guard !points.isEmpty else { return sizes.map { _ in CGMutablePath() } }
        let tail = sizes.map { _ in LaserRibbon() }
        // From the last settled point, so they join.
        if settledCount > 0 { addPoint(settledCount - 1, to: tail) }
        return joined(settled, tail)
    }

    /// The ribbons of settled points with the newest stretch added, which goes on from `tail`.
    private func joined(_ ribbons: [LaserRibbon], _ tail: [LaserRibbon]) -> [CGPath] {
        for index in settledCount..<points.count { addPoint(index, to: tail) }
        return zip(ribbons, tail).map { settledRibbon, tailRibbon in
            let path = settledRibbon.path.mutableCopy() ?? CGMutablePath()
            path.addPath(tailRibbon.path)
            return path
        }
    }

    /// Adds the points whose blend can't change any more, being `reach` behind the newest.
    private func settle() {
        let newest = along.last ?? 0
        while settledCount < points.count, newest - along[settledCount] >= Self.reach {
            addPoint(settledCount, to: settled)
            if let recent { addPoint(settledCount, to: recent) }
            settledCount += 1
        }
    }

    /// Empty ribbons that go on from point `index`, which the trail up to there has drawn.
    private func ribbons(from index: Int) -> [LaserRibbon] {
        let share = blended(index)
        return sizes.indices.map { LaserRibbon(from: points[index], width: share * sizes[$0] + rims[$0]) }
    }

    private func addPoint(_ index: Int, to ribbons: [LaserRibbon]) {
        let share = blended(index)
        for (offset, ribbon) in ribbons.enumerated() {
            ribbon.add(points[index], width: share * sizes[offset] + rims[offset])
        }
    }

    /// The average of the shares within `reach` on either side, nearer ones counting more.
    private func blended(_ index: Int) -> Double {
        let reach = Self.reach
        var (total, weights) = (0.0, 0.0)
        for other in neighbours(of: index, within: reach) {
            let weight = 1 - abs(along[other] - along[index]) / (reach * 1.0001)
            (total, weights) = (total + shares[other] * weight, weights + weight)
        }
        return weights > 0 ? total / weights : shares[index]
    }

    private func neighbours(of index: Int, within reach: Double) -> ClosedRange<Int> {
        var (low, high) = (index, index)
        while low > 0, along[index] - along[low - 1] <= reach { low -= 1 }
        while high < points.count - 1, along[high + 1] - along[index] <= reach { high += 1 }
        return low...high
    }
}

/// A line whose width changes along it, built as a filled shape: a disc at each point and a
/// tapered piece joining it to the one before. Every piece winds the same way, so where they
/// overlap the fill stays solid. A class, since it grows one path in place.
final class LaserRibbon {
    let path = CGMutablePath()
    private var last: (point: CGPoint, radius: Double)?

    /// A ribbon through `points`, `widths` wide at each.
    init(points: [CGPoint] = [], widths: [Double] = []) {
        for (point, width) in zip(points, widths) { add(point, width: width) }
    }

    /// An empty ribbon that goes on from `point`, drawn elsewhere.
    init(from point: CGPoint, width: Double) { last = (point, Self.radius(width)) }

    private static func radius(_ width: Double) -> Double { max(width / 2, 0.25) }

    func add(_ point: CGPoint, width: Double) {
        let radius = Self.radius(width)
        path.addArc(center: point, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        path.closeSubpath()
        if let last { join(last.point, last.radius, point, radius) }
        last = (point, radius)
    }

    /// The four-sided piece between two discs, wound the same way as the discs.
    private func join(_ from: CGPoint, _ fromRadius: Double, _ to: CGPoint, _ toRadius: Double) {
        let length = hypot(to.x - from.x, to.y - from.y)
        guard length > 0 else { return }
        let normal = CGPoint(x: -(to.y - from.y) / length, y: (to.x - from.x) / length)
        let corners = [offset(from, normal, -fromRadius), offset(to, normal, -toRadius),
                       offset(to, normal, toRadius), offset(from, normal, fromRadius)]
        path.addLines(between: corners)
        path.closeSubpath()
    }

    private func offset(_ point: CGPoint, _ normal: CGPoint, _ distance: Double) -> CGPoint {
        CGPoint(x: point.x + normal.x * distance, y: point.y + normal.y * distance)
    }
}
