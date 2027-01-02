import AppKit
import Testing
@testable import PointerColors

/// Only moves that could change the pair or the size may wake the main thread, and none of those may be lost.
@Suite("Pointer move filter")
struct PointerMoveFilterTests {
    private let home = CGRect(x: 0, y: 0, width: 1_920, height: 1_080)

    @Test func `Every move gets through until the display is known`() {
        let filter = PointerMoveFilter()
        #expect(filter.letsThrough(CGPoint(x: 5, y: 5), at: 1))
        filter.lookStarts()
        #expect(filter.letsThrough(CGPoint(x: 6, y: 5), at: 1.001))
    }

    @Test func `Moves inside the display stay out and the first one past any edge gets through`() {
        let filter = PointerMoveFilter()
        filter.setDisplay(home)
        for x in stride(from: 0.0, to: 1_920, by: 7) { #expect(!filter.letsThrough(CGPoint(x: x, y: 1_079.99), at: 1)) }
        for point in [CGPoint(x: -0.01, y: 5), CGPoint(x: 1_920, y: 5), CGPoint(x: 5, y: -0.01), CGPoint(x: 5, y: 1_080)] {
            #expect(filter.letsThrough(point, at: 1), "\(point)")
            filter.lookStarts()
        }
    }

    @Test func `One wake is enough until the main thread looks`() {
        let filter = PointerMoveFilter()
        filter.setDisplay(home)
        #expect(filter.letsThrough(CGPoint(x: 2_000, y: 5), at: 1))
        #expect(!filter.letsThrough(CGPoint(x: 2_001, y: 5), at: 1.001))
        filter.lookStarts()
        #expect(filter.letsThrough(CGPoint(x: 2_002, y: 5), at: 1.002))
    }

    @Test func `The app under the pointer is looked for every so often while it moves`() {
        let filter = PointerMoveFilter()
        filter.setDisplay(home)
        filter.setInterval(0.05)
        var looks: [TimeInterval] = []
        for step in 0..<1_000 {
            let now = 10 + Double(step) / 1_000
            guard filter.letsThrough(CGPoint(x: 5, y: 5), at: now) else { continue }
            filter.lookStarts()
            filter.looked(at: now)
            looks.append(now)
        }
        #expect(looks.count == 20)
        #expect(zip(looks, looks.dropFirst()).allSatisfy { $1 - $0 >= 0.05 && $1 - $0 < 0.052 })
        #expect(abs(filter.quiet(at: 11.079) - 0.08) < 0.0001)
    }

    /// The filter's rect holds exactly the points the main thread's own test counts as on the display, edges included.
    @MainActor
    @Test func `A screen's frame in event coordinates holds the same points`() {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        for screen in NSScreen.screens.map(\.frame) + [CGRect(x: -1_920, y: 300, width: 1_920, height: 1_080)] {
            let events = Automation.eventFrame(screen)
            for x in [screen.minX - 0.5, screen.minX, screen.midX, screen.maxX - 0.5, screen.maxX] {
                for y in [screen.minY - 0.5, screen.minY, screen.minY + 0.5, screen.midY, screen.maxY - 0.5, screen.maxY, screen.maxY + 0.5] {
                    let point = CGPoint(x: x, y: y)
                    #expect(events.contains(CGPoint(x: x, y: top - y)) == NSMouseInRect(point, screen, false), "\(point) in \(screen)")
                }
            }
        }
    }
}
