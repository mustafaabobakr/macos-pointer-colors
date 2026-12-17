import AppKit
import Foundation
import Testing
@testable import PointerColors

@Suite("Performance optimizations")
struct PerformanceOptimizationTests {
    @Test func `PairLibrary cached sections stay in sync across mutations`() throws {
        let suite = "perf-test-pair-library-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var library = PairLibrary(defaults: defaults)
        #expect(library.visibleSections.map(\.id) == PairSection.sections(for: library.visible).map(\.id))

        let custom = PointerPair.custom(name: "Test Neon", outline: RGBA(red: 1, green: 0, blue: 1), fill: RGBA(red: 0, green: 0, blue: 0))
        library.add(custom)
        #expect(library.visible.contains { $0.id == custom.id })
        #expect(library.visibleSections.last?.id == "custom")
        #expect(library.visibleSections.last?.pairs == [custom])

        library.setHidden(true, id: custom.id)
        #expect(!library.visible.contains { $0.id == custom.id })
        #expect(!library.visibleSections.contains { $0.id == "custom" })

        library.setHidden(false, id: custom.id)
        #expect(library.visibleSections.last?.pairs == [custom])

        library.remove(id: custom.id)
        #expect(!library.all.contains { $0.id == custom.id })
        #expect(!library.visibleSections.contains { $0.id == "custom" })
    }

    @MainActor
    @Test func `RingLayerView and PointerHoleMask skip redundant unchanged placements`() {
        let ring = RingLayerView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        var style = HighlightStyle()
        style.showsRing = false

        // Already hidden on init -> placing while disabled is a no-op.
        #expect(!ring.place(at: CGPoint(x: 50, y: 50), style: style))

        style.showsRing = true
        #expect(ring.place(at: CGPoint(x: 50, y: 50), style: style))
        #expect(!ring.place(at: CGPoint(x: 50, y: 50), style: style))
        #expect(ring.place(at: CGPoint(x: 60, y: 50), style: style))

        // Hiding transitions once, then becomes a no-op.
        #expect(ring.place(at: nil, style: style))
        #expect(!ring.place(at: nil, style: style))

        let hole = PointerHoleMask()
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        #expect(hole.place(hole: CGPoint(x: 100, y: 100), in: bounds))
        #expect(!hole.place(hole: CGPoint(x: 100, y: 100), in: bounds))
        #expect(hole.place(hole: CGPoint(x: 120, y: 100), in: bounds))
        #expect(hole.place(hole: nil, in: bounds))
        #expect(!hole.place(hole: nil, in: bounds))
    }

    @MainActor
    @Test func `MenuBarIcon caches rendered NSImage by pair and color mode`() {
        let pair = PointerPair.featured
        let first = MenuBarIcon.image(for: pair, colored: true)
        let second = MenuBarIcon.image(for: pair, colored: true)
        let mono = MenuBarIcon.image(for: pair, colored: false)

        #expect(first === second)
        #expect(first !== mono)
    }

    @MainActor
    @Test func `KeyPath subscript bindings mutate MagicMouseZoom and MouseButtons cleanly`() throws {
        let zoomSuite = "perf-test-zoom-\(UUID().uuidString)"
        let zoomDefaults = try #require(UserDefaults(suiteName: zoomSuite))
        defer { zoomDefaults.removePersistentDomain(forName: zoomSuite) }

        let zoom = MagicMouseZoom(defaults: zoomDefaults)
        let appID = try #require(zoom.nativeZoomApps.first?.id)
        let initialZoomOn = zoom[nativeZoomAppOn: appID]
        zoom[nativeZoomAppOn: appID] = !initialZoomOn
        #expect(zoom[nativeZoomAppOn: appID] == !initialZoomOn)
        #expect(!zoom[nativeZoomAppOn: "nonexistent.bundle.id"])

        let buttonsSuite = "perf-test-buttons-\(UUID().uuidString)"
        let buttonsDefaults = try #require(UserDefaults(suiteName: buttonsSuite))
        defer { buttonsDefaults.removePersistentDomain(forName: buttonsSuite) }

        let buttons = MouseButtons(defaults: buttonsDefaults)
        let navID = try #require(buttons.navigationApps.first?.id)
        let initialNavOn = buttons[navigationAppOn: navID]
        buttons[navigationAppOn: navID] = !initialNavOn
        #expect(buttons[navigationAppOn: navID] == !initialNavOn)
        #expect(!buttons[navigationAppOn: "nonexistent.bundle.id"])
    }

    @Test func `HighlightPreviewSample Equatable reflects setting changes`() {
        let base = HighlightPreviewSample(style: HighlightStyle(), pressScale: 0.75)
        var modified = base
        #expect(base == modified)

        modified.pressScale = 0.6
        #expect(base != modified)

        modified = base
        modified.style.showsRing = true
        #expect(base != modified)
    }
}
