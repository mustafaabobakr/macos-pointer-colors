import AppKit
import Foundation
import Testing
@testable import PointerColors

/// macOS posts `didChangeScreenParametersNotification` for every step of a brightness (HDR headroom) fade, about 60
/// a second for 2 seconds when the Dock opens, not just when a display is added, moved or resized.
@Suite("Screen layout changes", .serialized)
@MainActor
struct ScreenLayoutTests {
    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "screen-layout-test-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: suite)), suite)
    }

    private func postScreenParameters(times: Int) {
        for _ in 0..<times {
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApplication.shared)
        }
    }

    @Test func `The overlay keeps its windows through a brightness fade`() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let highlight = PointerHighlight(defaults: defaults)
        highlight.pulseOn = true
        let overlay = HighlightOverlay(settings: highlight, pair: { PointerPair(id: "p", name: "P", outline: RGBA(red: 1, green: 1, blue: 1), fill: RGBA(red: 0, green: 0, blue: 0)) }, pointerScale: { 1 })
        try await Task.sleep(for: .milliseconds(100))
        let before = overlay.windows.map(ObjectIdentifier.init)
        try #require(!before.isEmpty)

        postScreenParameters(times: 20)
        #expect(overlay.windows.map(ObjectIdentifier.init) == before)

        // A window that no longer covers its display, as after a display moved, is made again.
        overlay.windows[0].setFrame(CGRect(x: 10, y: 10, width: 200, height: 100), display: false)
        postScreenParameters(times: 1)
        #expect(overlay.windows.map(ObjectIdentifier.init) != before)
        #expect(overlay.windows.map(\.frame) == NSScreen.screens.map(\.frame))

        highlight.pulseOn = false
        try await Task.sleep(for: .milliseconds(100))
        #expect(overlay.windows.isEmpty)
    }

    @Test func `Automation keeps the current display through a brightness fade`() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let automation = Automation(settings: AppSettings(defaults: defaults), applyPair: { _ in }, applyScale: { _ in },
                                    showPair: { _ in }, showDisplay: { _, _ in }, mainPairID: { nil })
        let display = try #require(automation.displays.first)
        automation.simulatePointer(onDisplay: display)

        postScreenParameters(times: 20)
        #expect(automation.lastDisplayID == display.id)
    }
}
