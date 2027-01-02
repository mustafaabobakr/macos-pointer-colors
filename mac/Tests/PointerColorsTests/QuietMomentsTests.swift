import Foundation
import Testing
@testable import PointerColors

@Suite("Quiet moments", .serialized)
@MainActor
struct QuietMomentsTests {
    private func wait(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

    @Test func `Waits for quiet, then does one thing at a time in order`() async throws {
        let moments = QuietMoments()
        var isQuiet = false, done: [Int] = []
        moments.isQuiet = { isQuiet }
        for number in 1...3 { moments.add(UUID()) { done.append(number) } }
        try await wait(0.35)
        #expect(done.isEmpty)
        isQuiet = true
        try await wait(0.15)
        #expect(done.count <= 2 && done.first == 1, "One at a time")
        try await wait(0.4)
        #expect(done == [1, 2, 3])
    }

    @Test func `What's taken back is never done, and what's added later still is`() async throws {
        let moments = QuietMoments(), gone = UUID()
        var done: [String] = []
        moments.isQuiet = { true }
        moments.add(gone) { done.append("gone") }
        moments.remove(gone)
        try await wait(0.25)
        #expect(done.isEmpty)
        moments.add(UUID()) { done.append("later") }
        try await wait(0.25)
        #expect(done == ["later"])
    }
}
