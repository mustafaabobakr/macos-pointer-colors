import CoreGraphics

/// A scroll event's movement, which can be cut down before the app gets it.
@MainActor
struct ScrollEvent {
    let event: CGEvent

    init(_ event: CGEvent) {
        self.event = event
    }

    /// How far it moves content, in points: positive to the right and down.
    var delta: CGVector {
        CGVector(dx: Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)),
                 dy: Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)))
    }

    /// Leaves the event moving content only `kept` of its `delta`, each way. Every form an app may
    /// read it in, lines, fixed-point lines and whole points, is cut by the same share.
    func keep(_ kept: CGVector) {
        let whole = delta
        scale(.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2,
              by: Self.share(kept.dx, of: whole.dx))
        scale(.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1,
              by: Self.share(kept.dy, of: whole.dy))
    }

    /// `part` as a share of `whole`, 1 when there's nothing to share.
    nonisolated static func share(_ part: Double, of whole: Double) -> Double {
        whole == 0 ? 1 : min(max(part / whole, 0), 1)
    }

    private func scale(_ lines: CGEventField, _ fixed: CGEventField, _ points: CGEventField, by share: Double) {
        guard share != 1 else { return }
        // Read all three first: setting the lines works out the other two again from it.
        let (lineValue, fixedValue, pointValue) = (event.getIntegerValueField(lines), event.getDoubleValueField(fixed),
                                                   event.getIntegerValueField(points))
        event.setIntegerValueField(lines, value: Int64((Double(lineValue) * share).rounded()))
        event.setDoubleValueField(fixed, value: fixedValue * share)
        event.setIntegerValueField(points, value: Int64((Double(pointValue) * share).rounded()))
    }
}
