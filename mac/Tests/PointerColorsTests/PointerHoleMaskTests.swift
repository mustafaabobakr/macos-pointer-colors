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

    /// Pieces that meet partway through a pixel each cover part of it, which shows as a dark line across every effect.
    func testOnlyThePointersPixelIsClearWhereverItIs() {
        let spots: [(pointer: CGPoint, pixel: CGPoint)] = [
            (CGPoint(x: 50.3, y: 40.7), CGPoint(x: 50, y: 40)), (CGPoint(x: 50.5, y: 40.5), CGPoint(x: 50, y: 40)),
            // Whole numbers are the top left corner of a pixel, as in the display's own top left corner.
            (CGPoint(x: 50, y: 40), CGPoint(x: 50, y: 39)), (CGPoint(x: 0, y: 80), CGPoint(x: 0, y: 79)),
            (CGPoint(x: 99.9, y: 0.1), CGPoint(x: 99, y: 0)),
        ]
        for (pointer, pixel) in spots {
            let mask = PointerHoleMask()
            mask.place(hole: pointer, in: bounds)
            let frames = (mask.sublayers?.map(\.frame) ?? []).filter { $0.width > 0 && $0.height > 0 }
            XCTAssertTrue(frames.flatMap { [$0.minX, $0.minY, $0.maxX, $0.maxY] }.allSatisfy { $0 == $0.rounded() }, "\(pointer): \(frames)")
            XCTAssertFalse(frames.contains { $0.intersects(CGRect(origin: pixel, size: CGSize(width: 1, height: 1))) }, "\(pointer)")
            XCTAssertEqual(area(frames), 100 * 80 - 1, accuracy: 0.001, "\(pointer)")
        }
    }
}
