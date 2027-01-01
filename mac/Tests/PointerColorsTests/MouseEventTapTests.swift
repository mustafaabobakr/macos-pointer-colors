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
}
