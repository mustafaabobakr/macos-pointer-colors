import CoreGraphics
import Testing
@testable import PointerColors

/// Moves lag when macOS has to wait for the app's answer, so it may wait only for a hook that gives one.
@Suite("Mouse event tap")
struct MouseEventTapTests {
    private let moves: [CGEventType] = [.mouseMoved, .leftMouseDragged]

    @Test func `Moves that are only watched need no answer`() {
        let answered = MouseEventTap.answeredTypes(of: [(moves, true), ([.scrollWheel], false)])
        #expect(answered == [.scrollWheel])
    }

    @Test func `One hook that may change a move makes macOS wait for it`() {
        let answered = MouseEventTap.answeredTypes(of: [(moves, true), ([.mouseMoved], false)])
        #expect(answered == [.mouseMoved])
    }

    @Test func `The listening tap is on only while someone it can tell isn't paused`() {
        #expect(!MouseEventTap.needsListening(to: []))
        #expect(MouseEventTap.needsListening(to: [(moves, true, false)]))
        #expect(!MouseEventTap.needsListening(to: [(moves, true, true)]))
        // One feature pausing leaves another's moves alone.
        #expect(MouseEventTap.needsListening(to: [(moves, true, true), (moves, true, false)]))
        #expect(!MouseEventTap.needsListening(to: [([.scrollWheel], false, false), (moves, true, true)]))
        // Moves come through the tap that answers once any hook may change them, unless one of the types still doesn't.
        #expect(!MouseEventTap.needsListening(to: [(moves, false, false), (moves, true, false)]))
        #expect(MouseEventTap.needsListening(to: [([.mouseMoved], false, false), (moves, true, false)]))
    }
}

/// The highlight hears plain moves only while one can change something, and never misses one that does.
@Suite("Highlight moves")
struct HighlightMovesTests {
    @Test func `Each reason is enough, and none means no moves`() {
        func needs(_ showing: Bool = false, _ follows: Bool = false, _ held: Bool = false, _ look: Bool = false, on: Bool = true) -> Bool {
            HighlightOverlay.needsMoves(isActive: on, isShowing: showing, followsAlways: follows, keysAreHeld: held, mustLookForKeys: look)
        }
        #expect(!needs())
        #expect(needs(true))
        #expect(needs(false, true))
        #expect(needs(false, false, true))
        #expect(needs(false, false, false, true))
        #expect(!needs(true, true, true, true, on: false))
    }
}
