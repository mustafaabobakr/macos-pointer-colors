import AppKit
import XCTest
@testable import PointerColors

/// Laser screenshots: the area they keep, where it lands on a display, and their settings.
@MainActor
final class LaserShotTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let name = "LaserShotTests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    // MARK: Area

    func testAreaGrowsByReachAndMarginOnEverySide() {
        let trail = CGRect(x: 100, y: 200, width: 50, height: 30)
        XCTAssertEqual(LaserShotArea.area(around: trail, reach: 7, margin: 20),
                       CGRect(x: 73, y: 173, width: 104, height: 84))
        XCTAssertEqual(LaserShotArea.area(around: trail, reach: 0, margin: 0), trail)
    }

    func testClicksAndTinyDragsTakeNoScreenshot() {
        XCTAssertNil(LaserShotArea.area(around: CGRect(x: 5, y: 5, width: 0, height: 0), reach: 7, margin: 20))
        XCTAssertNil(LaserShotArea.area(around: CGRect(x: 5, y: 5, width: 9, height: 9), reach: 7, margin: 20))
        XCTAssertNotNil(LaserShotArea.area(around: CGRect(x: 5, y: 5, width: 10, height: 0), reach: 7, margin: 20),
                        "a straight line counts")
    }

    func testSourceRectIsTopLeftAndCutToTheDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
        // 100 from the left and 50 from the bottom: 800 - 150 = 650 from the top.
        XCTAssertEqual(LaserShotArea.sourceRect(CGRect(x: 100, y: 50, width: 200, height: 100), on: display),
                       CGRect(x: 100, y: 650, width: 200, height: 100))
        // Past the left and top edges: only what's on the display.
        XCTAssertEqual(LaserShotArea.sourceRect(CGRect(x: -40, y: 750, width: 100, height: 100), on: display),
                       CGRect(x: 0, y: 0, width: 60, height: 50))
        XCTAssertNil(LaserShotArea.sourceRect(CGRect(x: 2000, y: 0, width: 10, height: 10), on: display))
    }

    func testSourceRectOnASecondDisplay() {
        // A display to the right of and above the main one.
        let display = CGRect(x: 1000, y: 200, width: 1600, height: 900)
        XCTAssertEqual(LaserShotArea.sourceRect(CGRect(x: 1100, y: 1000, width: 50, height: 40), on: display),
                       CGRect(x: 100, y: 60, width: 50, height: 40))
    }

    func testDisplayHoldingMostOfTheArea() {
        let frames = [CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 1000, y: 0, width: 1000, height: 800)]
        XCTAssertEqual(LaserShotArea.displayIndex(for: CGRect(x: 950, y: 10, width: 100, height: 10), among: frames), 0,
                       "a tie goes to the first")
        XCTAssertEqual(LaserShotArea.displayIndex(for: CGRect(x: 980, y: 10, width: 100, height: 10), among: frames), 1)
        XCTAssertNil(LaserShotArea.displayIndex(for: CGRect(x: 5000, y: 0, width: 10, height: 10), among: frames))
    }

    // MARK: Delivery

    /// A shot that copies to `pasteboard` of its own and saves to `folder`, and opens nothing.
    private func shot(into folder: URL) throws -> LaserShot {
        let highlight = PointerHighlight(defaults: makeDefaults().0)
        (highlight.laserShotOn, highlight.laserShotCopies, highlight.laserShotSaves) = (true, true, true)
        (highlight.laserShotFolder, highlight.laserShotOpener) = (folder.path(percentEncoded: false), .none)
        return try XCTUnwrap(LaserShot(settings: highlight, area: CGRect(x: 0, y: 0, width: 10, height: 10), overlayWindows: []))
    }

    private func picture(width: Int, height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt32.self)
        for index in 0..<(context.bytesPerRow / 4 * height) { pixels[index] = UInt32(truncatingIfNeeded: index &* 2_654_435_761) | 0xFF }
        return try XCTUnwrap(context.makeImage())
    }

    private func withFolderAndPasteboard(_ body: (URL, NSPasteboard) async throws -> Void) async throws {
        let folder = URL.temporaryDirectory.appending(path: "LaserShotTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { try? FileManager.default.removeItem(at: folder); pasteboard.releaseGlobally() }
        try await body(folder, pasteboard)
    }

    private func files(in folder: URL) throws -> [URL] { try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) }

    private func copiedWidth(_ pasteboard: NSPasteboard) -> Int? { pasteboard.data(forType: .png).flatMap(NSBitmapImageRep.init(data:))?.pixelsWide }

    func testAPictureIsCopiedAndSavedWholeWhileTheMainThreadGoesOn() async throws {
        try await withFolderAndPasteboard { folder, pasteboard in
            let image = try picture(width: 2_400, height: 1_600), shot = try shot(into: folder), deliveries = LaserShotDeliveries()
            var beats = 0
            let beat = Timer(timeInterval: 0.002, repeats: true) { _ in MainActor.assumeIsolated { beats += 1 } }
            RunLoop.main.add(beat, forMode: .common)
            try await deliveries.add(image) { try shot.handOver($0, to: pasteboard) }
            beat.invalidate()
            XCTAssertGreaterThan(beats, 3, "The main thread went on while the PNG was made")
            let saved = try files(in: folder).map { try Data(contentsOf: $0) }
            XCTAssertEqual(saved, [NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])], "The same file as ever")
            XCTAssertEqual(pasteboard.data(forType: .png), saved.first)
            XCTAssertTrue(deliveries.isEmpty)
        }
    }

    func testTheLastOfTwoQuickShotsStaysOnTheClipboard() async throws {
        try await withFolderAndPasteboard { folder, pasteboard in
            let shot = try shot(into: folder), deliveries = LaserShotDeliveries()
            let big = try picture(width: 2_400, height: 1_600), small = try picture(width: 20, height: 20)
            let first = Task { try await deliveries.add(big) { try shot.handOver($0, to: pasteboard) } }
            while deliveries.isEmpty { await Task.yield() }
            try await deliveries.add(small) { try shot.handOver($0, to: pasteboard) }
            try await first.value
            XCTAssertEqual(copiedWidth(pasteboard), 20)
            XCTAssertEqual(try files(in: folder).count, 2)
        }
    }

    func testAPictureThatFailsDoesntHoldUpTheNext() async throws {
        let deliveries = LaserShotDeliveries(), image = try picture(width: 400, height: 400)
        var done: [Int] = []
        let first = Task { try await deliveries.add(image) { _ in done.append(1); throw CocoaError(.fileWriteNoPermission) } }
        while deliveries.isEmpty { await Task.yield() }
        try await deliveries.add(image) { _ in done.append(2) }
        do { try await first.value; XCTFail("The first throws what it threw") } catch { XCTAssertEqual((error as? CocoaError)?.code, .fileWriteNoPermission) }
        XCTAssertEqual(done, [1, 2])
        XCTAssertTrue(deliveries.isEmpty)
    }

    func testQuittingFinishesWhatsWaitingAtOnceAndOnlyOnce() async throws {
        try await withFolderAndPasteboard { folder, pasteboard in
            let shot = try shot(into: folder), deliveries = LaserShotDeliveries()
            let big = try picture(width: 1_200, height: 800), small = try picture(width: 20, height: 20)
            let first = Task { try await deliveries.add(big) { try shot.handOver($0, to: pasteboard) } }
            while deliveries.isEmpty { await Task.yield() }
            let second = Task { try await deliveries.add(small) { try shot.handOver($0, to: pasteboard) } }
            await Task.yield()
            deliveries.finishNow()
            let saved = try files(in: folder).count
            XCTAssertGreaterThanOrEqual(saved, 1, "Saved before the app is gone, without waiting for a task")
            try await first.value
            try await second.value
            XCTAssertEqual(try files(in: folder).count, 2, "Each picture once")
            XCTAssertEqual(copiedWidth(pasteboard), 20)
        }
    }

    // MARK: Settings

    func testStartsOffWithClipboardFolderAndTrail() {
        let highlight = PointerHighlight(defaults: makeDefaults().0)
        XCTAssertFalse(highlight.laserShotOn)
        XCTAssertEqual(highlight.laserShotMargin, 20)
        XCTAssertTrue(highlight.laserShotIncludesTrail)
        XCTAssertTrue(highlight.laserShotCopies)
        XCTAssertTrue(highlight.laserShotSaves)
        XCTAssertTrue(highlight.laserShotFolder.hasSuffix("/Desktop") || highlight.laserShotFolder.hasSuffix("/Desktop/"))
        XCTAssertEqual(highlight.laserShotOpener, LaserShotOpener.none)
        XCTAssertEqual(highlight.laserShotZoomOut, .both)
        XCTAssertTrue(highlight.laserShotWholeZoom)
        XCTAssertTrue(highlight.laserShotOnlyZoomed)
    }

    func testOnlyWhileZoomedSkipsShotsWithoutAZoom() {
        let highlight = PointerHighlight(defaults: makeDefaults().0)
        XCTAssertFalse(highlight.takesLaserShot(zoomed: true), "screenshots off")
        highlight.laserShotOn = true
        XCTAssertTrue(highlight.takesLaserShot(zoomed: true))
        XCTAssertFalse(highlight.takesLaserShot(zoomed: false))
        highlight.laserShotOnlyZoomed = false
        XCTAssertTrue(highlight.takesLaserShot(zoomed: false))
        XCTAssertTrue(highlight.takesLaserShot(zoomed: true))
    }

    func testOffTakesNoShot() {
        let highlight = PointerHighlight(defaults: makeDefaults().0)
        XCTAssertNil(LaserShot(settings: highlight, trail: CGRect(x: 0, y: 0, width: 100, height: 100), reach: 7, overlayWindows: []))
        highlight.laserShotOn = true
        XCTAssertNotNil(LaserShot(settings: highlight, trail: CGRect(x: 0, y: 0, width: 100, height: 100), reach: 7, overlayWindows: []))
    }

    func testShotTakesTheSettingsOfItsMoment() throws {
        let highlight = PointerHighlight(defaults: makeDefaults().0)
        (highlight.laserShotOn, highlight.laserShotMargin, highlight.laserShotSaves) = (true, 40, false)
        (highlight.laserShotCopies, highlight.laserShotIncludesTrail, highlight.laserShotOpener) = (false, false, .defaultApp)
        let shot = try XCTUnwrap(LaserShot(settings: highlight, trail: CGRect(x: 0, y: 0, width: 100, height: 100),
                                           reach: 5, overlayWindows: [7]))
        XCTAssertEqual(shot.area, CGRect(x: -45, y: -45, width: 190, height: 190))
        XCTAssertNil(shot.folder)
        XCTAssertFalse(shot.copies)
        XCTAssertFalse(shot.includesTrail)
        XCTAssertEqual(shot.opener, .defaultApp)
        XCTAssertEqual(shot.overlayWindows, [7])
        XCTAssertEqual(shot.zoomOut, .both)
        highlight.laserShotZoomOut = .lens
        XCTAssertEqual(LaserShot(settings: highlight, trail: CGRect(x: 0, y: 0, width: 100, height: 100),
                                 reach: 5, overlayWindows: [])?.zoomOut, .lens)
    }

    func testBackupRoundTripCarriesEveryScreenshotSetting() throws {
        let (source, sourceName) = makeDefaults()
        let highlight = PointerHighlight(defaults: source)
        highlight.laserShotOn = true
        highlight.laserShotMargin = 135
        highlight.laserShotIncludesTrail = false
        highlight.laserShotCopies = false
        highlight.laserShotSaves = false
        highlight.laserShotFolder = "/tmp/Laser shots"
        highlight.laserShotOpener = .cleanShot
        highlight.laserShotZoomOut = .wholeScreen
        highlight.laserShotWholeZoom = false
        highlight.laserShotOnlyZoomed = false
        let data = try SettingsBackup(defaults: source, domain: sourceName).export(launchAtLogin: false)

        let (target, targetName) = makeDefaults()
        try SettingsBackup(defaults: target, domain: targetName).restore(from: data)
        let restored = PointerHighlight(defaults: target)
        XCTAssertTrue(restored.laserShotOn)
        XCTAssertEqual(restored.laserShotMargin, 135)
        XCTAssertFalse(restored.laserShotIncludesTrail)
        XCTAssertFalse(restored.laserShotCopies)
        XCTAssertFalse(restored.laserShotSaves)
        XCTAssertEqual(restored.laserShotFolder, "/tmp/Laser shots")
        XCTAssertEqual(restored.laserShotOpener, .cleanShot)
        XCTAssertEqual(restored.laserShotZoomOut, .wholeScreen)
        XCTAssertFalse(restored.laserShotWholeZoom)
        XCTAssertFalse(restored.laserShotOnlyZoomed)
    }

    // MARK: The app's own folder

    func testStoreCountsAndDeletesOnlyItsScreenshots() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LaserShotStore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LaserShotStore(folder: folder)
        XCTAssertEqual(store.usage.count, 0, "no folder yet counts as empty")

        let made = try store.prepared()
        try Data(count: 100).write(to: made.appending(path: "Laser 1.png"))
        try Data(count: 50).write(to: made.appending(path: "Laser 2.PNG"))
        try Data(count: 7).write(to: made.appending(path: "notes.txt"))
        XCTAssertEqual(store.usage.count, 2)
        XCTAssertEqual(store.usage.bytes, 150)

        try store.deleteAll()
        XCTAssertEqual(store.usage.count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: made.appending(path: "notes.txt").path(percentEncoded: false)),
                      "only screenshots are deleted")
    }

    func testStoreLivesInTheAppsFolder() {
        XCTAssertEqual(LaserShotStore().folder.lastPathComponent, "Screenshots")
        XCTAssertEqual(LaserShotStore().folder.deletingLastPathComponent().standardizedFileURL,
                       BatteryHistoryStore.defaultFolder.standardizedFileURL)
    }

    func testZoomOutChoiceEndsTheRightZooms() {
        XCTAssertFalse(LaserShotZoomOut.off.endsZoom(.wholeScreen))
        XCTAssertFalse(LaserShotZoomOut.off.endsZoom(.lens))
        XCTAssertTrue(LaserShotZoomOut.wholeScreen.endsZoom(.wholeScreen))
        XCTAssertFalse(LaserShotZoomOut.wholeScreen.endsZoom(.lens))
        XCTAssertTrue(LaserShotZoomOut.lens.endsZoom(.lens))
        XCTAssertFalse(LaserShotZoomOut.lens.endsZoom(.wholeScreen))
        XCTAssertTrue(LaserShotZoomOut.both.endsZoom(.wholeScreen))
        XCTAssertTrue(LaserShotZoomOut.both.endsZoom(.lens))
    }

    func testWholeZoomShotKeepsTheZoomsAreaWithoutMargin() throws {
        let highlight = PointerHighlight(defaults: makeDefaults().0)
        let lens = CGRect(x: 300, y: 200, width: 400, height: 250)
        XCTAssertNil(LaserShot(settings: highlight, area: lens, overlayWindows: []), "screenshots off")
        highlight.laserShotOn = true
        highlight.laserShotMargin = 80
        XCTAssertEqual(try XCTUnwrap(LaserShot(settings: highlight, area: lens, overlayWindows: [])).area, lens)
    }
}
