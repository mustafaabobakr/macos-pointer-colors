import XCTest
@testable import PointerColors

/// The mask that keeps the pixel under the pointer clear, so screenshot apps skip the overlay.
@MainActor
final class PointerHoleMaskTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 100, height: 80)

    /// Area covered by the pieces, which must not overlap.
    private func area(_ rects: [CGRect]) -> Double { rects.map { $0.width * $0.height }.reduce(0, +) }

    func testPiecesCoverEverythingButTheHole() {
        let hole = CGRect(x: 40, y: 30, width: 2, height: 2)
        let pieces = PointerHoleMask.pieces(of: bounds, around: hole)
        XCTAssertEqual(area(pieces), 100 * 80 - 4, accuracy: 0.001)
        XCTAssertFalse(pieces.contains { $0.intersects(hole) })
        XCTAssertTrue(pieces.contains { $0.contains(CGPoint(x: 10, y: 10)) })
    }

    func testNoHoleCoversEverything() {
        XCTAssertEqual(PointerHoleMask.pieces(of: bounds, around: .null).first, bounds)
        let away = CGRect(x: 500, y: 500, width: 2, height: 2)
        XCTAssertEqual(PointerHoleMask.pieces(of: bounds, around: away).first, bounds)
    }

    func testHoleAtTheEdgeLeavesNoNegativePieces() {
        let hole = CGRect(x: -1, y: -1, width: 2, height: 2)
        let pieces = PointerHoleMask.pieces(of: bounds, around: hole)
        XCTAssertTrue(pieces.allSatisfy { $0.width >= 0 && $0.height >= 0 })
        XCTAssertFalse(pieces.contains { $0.contains(CGPoint(x: 0.5, y: 0.5)) })
        XCTAssertTrue(pieces.contains { $0.contains(CGPoint(x: 50, y: 50)) })
    }

    func testPlaceUsesTheViewsOwnCoordinates() {
        let mask = PointerHoleMask()
        let shifted = CGRect(x: 10, y: 20, width: 100, height: 80)
        mask.place(hole: CGPoint(x: 50, y: 60), in: shifted)
        XCTAssertEqual(mask.frame, shifted)
        let frames = mask.sublayers?.map(\.frame) ?? []
        XCTAssertEqual(frames.count, 4)
        // The pointer is at (40, 40) in the mask's own coordinates, the top left corner of its pixel.
        XCTAssertFalse(frames.contains { $0.contains(CGPoint(x: 40.5, y: 39.5)) })
        XCTAssertTrue(frames.contains { $0.contains(CGPoint(x: 45, y: 39.5)) })
    }

    /// Pieces that meet partway through a pixel each cover part of it, which shows as a dark line across every effect. And macOS's
    /// window picker looks at the pixel above the pointer's, so that one has to be clear too.
    func testOnlyThePointersPixelAndTheOneAboveAreClear() {
        let places: [(pointer: CGPoint, hole: CGRect)] = [
            (CGPoint(x: 50.3, y: 40.7), CGRect(x: 50, y: 40, width: 1, height: 2)),
            (CGPoint(x: 50.9, y: 40.1), CGRect(x: 50, y: 40, width: 1, height: 2)),
            // A whole `y` is the top of the row below it.
            (CGPoint(x: 50, y: 40), CGRect(x: 50, y: 39, width: 1, height: 2)),
            // The display's corners: nothing is above its top row.
            (CGPoint(x: 0, y: 80), CGRect(x: 0, y: 79, width: 1, height: 1)),
            (CGPoint(x: 99.9, y: 0.1), CGRect(x: 99, y: 0, width: 1, height: 2)),
        ]
        for (pointer, hole) in places {
            let mask = PointerHoleMask()
            mask.place(hole: pointer, in: bounds)
            let frames = (mask.sublayers?.map { $0.frame.intersection(bounds) } ?? []).filter { $0.width > 0 && $0.height > 0 }
            XCTAssertFalse(frames.contains { $0.intersects(hole) }, "\(pointer): \(frames)")
            XCTAssertEqual(area(frames), 100 * 80 - hole.width * hole.height, accuracy: 0.001, "\(pointer)")
        }
    }
}
