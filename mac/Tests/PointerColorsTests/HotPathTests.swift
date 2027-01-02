import AppKit
import Foundation
import Testing
@testable import PointerColors

/// The faster paths against what they replaced: same numbers, less work.
@Suite("Hot paths")
struct HotPathTests {
    // MARK: Laser

    @MainActor private static func laserStyle(_ look: LaserLook) -> HighlightStyle {
        var style = HighlightStyle()
        style.laserLook = look
        style.laserOutlined = true
        return style
    }

    /// The paths a laser view shows now, one per layer of its trail.
    @MainActor private static func paths(_ view: LaserLayerView) -> [CGPath?] {
        (view.layer?.sublayers?.last?.sublayers ?? []).map { ($0 as? CAShapeLayer)?.path }
    }

    @MainActor
    @Test(arguments: LaserLook.allCases)
    func `A laser trail costs a display nothing until it comes near, then shows whole`(look: LaserLook) {
        let style = Self.laserStyle(look), frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        // The same stroke in a display's own coordinates, and where nothing is ever out of reach.
        let far = LaserLayerView(frame: frame), whole = LaserLayerView(frame: CGRect(x: 0, y: 0, width: 4000, height: 300))
        let points = (0...40).map { CGPoint(x: 1500 - Double($0) * 30, y: 150 + Double($0 % 5) * 6) }
        for view in [far, whole] { view.startStroke(at: points[0], style: style, time: 0) }
        #expect(Self.paths(far).allSatisfy { $0 == nil })
        #expect(Self.paths(whole).allSatisfy { $0 != nil })
        var wentDark = true
        for (step, point) in points.enumerated().dropFirst() {
            for view in [far, whole] { view.extendStroke(to: point, style: style, time: Double(step) / 60) }
            if point.x > 500 { wentDark = wentDark && Self.paths(far).allSatisfy { $0 == nil } }
            // Anywhere it could show, it's the whole trail, not just the part since it arrived.
            if point.x <= 400 { #expect(Self.paths(far) == Self.paths(whole)) }
        }
        #expect(wentDark)
        #expect(!Self.paths(far).isEmpty)
    }

    @MainActor
    @Test func `A laser move that crosses a whole display in one step shows on it`() {
        let style = Self.laserStyle(.goodNotes)
        let view = LaserLayerView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        view.startStroke(at: CGPoint(x: -600, y: 150), style: style, time: 0)
        view.extendStroke(to: CGPoint(x: 1000, y: 150), style: style, time: 0.01)
        #expect(Self.paths(view).allSatisfy { $0 != nil })
    }

    /// A long trail is drawn in two parts while it grows. Done, it's the one shape per part it always was, whatever ends it.
    @MainActor
    @Test(arguments: LaserLook.allCases)
    func `A long laser trail ends as one whole shape`(look: LaserLook) throws {
        let style = Self.laserStyle(look), frame = CGRect(x: 0, y: 0, width: 2_000, height: 800)
        let points = (0...400).map { CGPoint(x: 50 + Double($0) * 4, y: 400 + sin(Double($0) * 0.1) * 200) }
        let view = LaserLayerView(frame: frame)
        view.startStroke(at: points[0], style: style, time: 0)
        for (step, point) in points.enumerated().dropFirst() { view.extendStroke(to: point, style: style, time: Double(step) / 125) }
        let stroke = try #require(view.layer?.sublayers?.last), growing = Self.paths(view)
        #expect(stroke.sublayers?.allSatisfy { $0.sublayers?.count == 1 } == true, "Parted while it grows")
        view.joinStroke()
        #expect(stroke.sublayers?.allSatisfy { $0.sublayers == nil && $0.opacity == 1 } == true)
        // Every part reaches the newest point again.
        for (whole, part) in zip(Self.paths(view), growing) {
            let whole = try #require(whole), part = try #require(part)
            #expect(whole.boundingBox.maxX > part.boundingBox.maxX)
            #expect(whole.boundingBox.minX == part.boundingBox.minX)
        }
        let colors = stroke.sublayers?.map { ($0 as? CAShapeLayer).flatMap { look == .classic ? $0.strokeColor : $0.fillColor }?.alpha }
        #expect(colors == style.laserTrailParts.map { CGFloat($0.opacity) })
        // Going on after that parts it again, and the release makes it whole.
        for step in 401...600 { view.extendStroke(to: CGPoint(x: 50 + Double(step) * 3, y: 300), style: style, time: Double(step) / 125) }
        #expect(stroke.sublayers?.allSatisfy { $0.sublayers?.count == 1 } == true)
        view.finishStroke(style: style)
        #expect(stroke.sublayers?.allSatisfy { $0.sublayers == nil } == true)
    }

    // MARK: Magic Mouse

    @MainActor
    @Test func `Touches are read only while Pointer Colors' own detection has a say`() throws {
        let suite = "hot-path-touches-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let zoom = MagicMouseZoom(defaults: defaults)
        #expect(!zoom.isOn)
        for detection in TapDetection.allCases + TapDetection.allCases.reversed() {
            zoom.tapDetection = detection
            #expect(zoom.touches.readsFrames == detection.usesOwnTaps)
        }
    }
}
