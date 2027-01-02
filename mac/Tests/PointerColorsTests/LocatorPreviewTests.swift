import AppKit
import SwiftUI
import Testing
@testable import PointerColors

/// The locator's preview in Preferences › Automation: Core Animation plays its ring, so the page isn't laid out again for
/// every frame, and it still looks and behaves like the ring drawn frame by frame.
@MainActor
@Suite("Locator preview")
struct LocatorPreviewTests {
    private let pair = PointerPair.featured
    private let look = LocatorLook()

    private func view(_ look: LocatorLook, scale: Double = 2, reduceMotion: Bool = false) -> LocatorRingView {
        let view = LocatorRingView(frame: CGRect(x: 0, y: 0, width: 600, height: 300))
        view.show(look, pair: pair, pointerScale: scale, reduceMotion: reduceMotion)
        return view
    }

    private func rings(_ view: LocatorRingView) -> [CAShapeLayer] { (view.layer?.sublayers ?? []).compactMap { $0 as? CAShapeLayer } }

    private func play(_ ring: CAShapeLayer) throws -> (group: CAAnimationGroup, path: CABasicAnimation, fade: CAKeyframeAnimation) {
        let group = try #require(ring.animation(forKey: LocatorRingView.animationKey) as? CAAnimationGroup)
        return (group, try #require(group.animations?.first as? CABasicAnimation), try #require(group.animations?.last as? CAKeyframeAnimation))
    }

    private func radius(_ path: Any?) -> Double { path.map { ($0 as! CGPath).boundingBox.width / 2 } ?? -1 }

    @Test func `It closes in as the look says, then rests a second, over and over`() throws {
        for reduceMotion in [false, true] {
            let view = view(look, reduceMotion: reduceMotion), both = rings(view)
            #expect(both.map(\.lineWidth) == [look.outlineWidth, look.fillWidth])
            #expect(both.map(\.opacity) == [0, 0])
            for ring in both {
                let (group, path, fade) = try play(ring)
                #expect(group.duration == look.duration + 1)
                #expect(group.repeatCount == .infinity)
                #expect(path.duration == look.duration && fade.duration == look.duration)
                #expect(abs(radius(path.fromValue) - look.startRadius(pointerScale: 2, reduceMotion: reduceMotion)) < 0.001)
                #expect(abs(radius(path.toValue) - look.endRadius(pointerScale: 2)) < 0.001)
                #expect(fade.keyTimes == [0, NSNumber(value: LocatorLook.fadeStart), 1])
            }
        }
    }

    @Test func `It starts over when a setting changes, and plays on through a new pair, size or window`() throws {
        let view = view(look), started = try play(rings(view)[0]).group.beginTime
        view.show(look, pair: .macOSDark, pointerScale: 2, reduceMotion: false)
        #expect(try play(rings(view)[0]).group.beginTime == started)
        #expect(rings(view)[1].strokeColor == PointerPair.macOSDark.fill.cgColor(alpha: 1))

        view.show(look, pair: .macOSDark, pointerScale: 3, reduceMotion: false)
        view.setFrameSize(CGSize(width: 500, height: 320))
        view.layoutSubtreeIfNeeded()
        let (group, path, _) = try play(rings(view)[0])
        #expect(group.beginTime == started)
        #expect(abs(radius(path.toValue) - look.endRadius(pointerScale: 3)) < 0.001)
        #expect(abs((path.toValue as! CGPath).boundingBox.midX - 250) < 0.001)

        view.show(LocatorLook(duration: 2), pair: .macOSDark, pointerScale: 3, reduceMotion: false)
        let again = try play(rings(view)[0]).group
        #expect(again.beginTime > started && again.duration == 3)
    }

    /// What's on screen against the numbers the ring drawn frame by frame takes from the look.
    @Test func `On screen it's as wide and as solid as the look says at every moment`() async throws {
        _ = NSApplication.shared
        let slow = LocatorLook(duration: 2), view = view(slow)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.02
        window.ignoresMouseEvents = true
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let ring = rings(view)[0], started = try play(ring).group.beginTime
        var checked = 0
        for _ in 0..<12 {
            try await Task.sleep(for: .milliseconds(150))
            guard let now = ring.presentation() else { continue }
            let progress = (CACurrentMediaTime() - started) / slow.duration
            guard progress < 0.97, let path = now.path else { continue }
            #expect(abs(radius(path) - slow.radius(at: progress, pointerScale: 2, reduceMotion: false)) < 3, "at \(progress)")
            #expect(abs(Double(now.opacity) - LocatorLook.opacity(at: progress)) < 0.06, "at \(progress)")
            checked += 1
        }
        #expect(checked >= 6)
    }

    @Test func `It never takes a click or a scroll from the page`() {
        #expect(view(look).hitTest(CGPoint(x: 300, y: 150)) == nil)
    }

    /// Counts how often SwiftUI goes through the page the preview is on while nobody touches it.
    @Test func `The page isn't gone through again for every frame`() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.02
        window.ignoresMouseEvents = true
        let page = CountingPage(rootView: AnyView(LocatorPreview(look: look, pair: pair, pointerScale: 2)))
        window.contentView = page
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(300))
        let settled = page.updates
        try await Task.sleep(for: .milliseconds(500))
        #expect(page.updates - settled <= 2)
    }
}

/// A page that counts its own updates.
private final class CountingPage: NSHostingView<AnyView> {
    private(set) var updates = 0

    override func layout() {
        updates += 1
        super.layout()
    }
}
