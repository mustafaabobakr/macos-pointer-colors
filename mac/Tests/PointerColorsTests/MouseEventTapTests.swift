import CoreGraphics
import Testing
@testable import PointerColors

/// Moves lag when macOS has to wait for the app's answer, so it may wait only for a hook that gives one.
@Suite("Mouse event tap")
struct MouseEventTapTests {
    private let moves: [CGEventType] = [.mouseMoved, .leftMouseDragged]

    private func hook(_ types: [CGEventType], _ role: MouseEventTap.Role, paused: Bool = false) -> MouseEventTap.Hook {
        MouseEventTap.Hook(types: types, role: role, isPaused: paused)
    }

    @Test func `Moves that are only watched need no answer`() {
        #expect(MouseEventTap.answeredTypes(of: [hook(moves, .watches), hook([.scrollWheel], .answers)]) == [.scrollWheel])
    }

    @Test func `One hook that may change a move makes macOS wait for it`() {
        #expect(MouseEventTap.answeredTypes(of: [hook(moves, .watches), hook([.mouseMoved], .answers)]) == [.mouseMoved])
    }

    @Test func `The listening tap is on only while someone it can tell isn't paused`() {
        #expect(!MouseEventTap.needsListening(to: []))
        #expect(MouseEventTap.needsListening(to: [hook(moves, .watches)]))
        #expect(!MouseEventTap.needsListening(to: [hook(moves, .watches, paused: true)]))
        // One feature pausing leaves another's moves alone.
        #expect(MouseEventTap.needsListening(to: [hook(moves, .watches, paused: true), hook(moves, .watches)]))
        #expect(!MouseEventTap.needsListening(to: [hook([.scrollWheel], .answers), hook(moves, .watches, paused: true)]))
        // Moves come through the tap that answers once any hook may change them, unless one of the types still doesn't.
        #expect(!MouseEventTap.needsListening(to: [hook(moves, .answers), hook(moves, .watches)]))
        #expect(MouseEventTap.needsListening(to: [hook([.mouseMoved], .answers), hook(moves, .watches)]))
    }

    @Test func `A hook that answers at times makes macOS wait only while it isn't paused`() {
        let scrolls: [CGEventType] = [.scrollWheel, .mouseMoved]
        let paused = [hook(scrolls, .answersAtTimes, paused: true), hook(moves, .watches)], on = [hook(scrolls, .answersAtTimes), hook(moves, .watches)]
        #expect(MouseEventTap.answeredTypes(of: paused).isEmpty)
        #expect(MouseEventTap.needsListening(to: paused))
        #expect(MouseEventTap.answeredTypes(of: on) == Set(scrolls))
        // The drags still come only through the listening tap, so it stays on for them.
        #expect(MouseEventTap.needsListening(to: on))
        #expect(!MouseEventTap.needsListening(to: [hook(moves, .answersAtTimes), hook(moves, .watches)]))
    }

    @Test func `No type comes through both of the taps that answer`() {
        let hooks = [hook([.scrollWheel, .otherMouseDown], .answers), hook([.scrollWheel, .mouseMoved], .answersAtTimes), hook(moves + [.otherMouseDown], .watches)]
        let types = MouseEventTap.tapTypes(for: hooks)
        #expect(types[.answers] == [.scrollWheel, .otherMouseDown])
        #expect(types[.answersAtTimes] == [.mouseMoved])
        #expect(types[.watches] == Set(moves))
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
