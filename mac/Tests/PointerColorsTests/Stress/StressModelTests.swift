import AppKit
import XCTest
@testable import PointerColors

/// Everything that isn't drawn: saved data at 1, 10 and 100 times its usual size, the work behind
/// each mouse event, the calls to macOS, and the update check on a slow or broken network.
@MainActor
final class StressModelTests: XCTestCase {
    override func setUp() async throws { try Stress.require() }

    /// A mouse used daily: a 1% drop every 4 hours, charged from 10% to full.
    static func history(readings count: Int, endingAt end: Date = .now) -> BatteryHistory {
        var mouse = MouseHistory(id: "stress", name: "Stress Mouse", checkedAt: end)
        let step = 4 * 3_600.0, first = end.addingTimeInterval(-Double(count) * step)
        for index in 0..<count {
            let place = index % 91, date = first.addingTimeInterval(Double(index) * step)
            mouse.readings.append(BatteryReading(date: date, until: place == 0 ? date + 3_600 : nil, level: 100 - place,
                                                 isCharging: place == 0, state: .inUse,
                                                 inUseSeconds: step * (0.2 + Double(index % 5) * 0.1), idleSeconds: step * (0.8 - Double(index % 5) * 0.1)))
        }
        return BatteryHistory(mice: [mouse])
    }

    // MARK: Battery

    /// The save that runs once a minute for as long as the app is open, and the load at launch.
    func testBatteryHistorySaveAndLoad() throws {
        let folder = URL.temporaryDirectory.appending(path: "stress-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = BatteryHistoryStore(defaults: Stress.defaults(self), folder: folder)
        for count in [200, 2_000, 20_000] {
            var history = Self.history(readings: count)
            let reading = MouseBatteryReading(id: "stress", name: "Stress Mouse", level: 50)
            Stress.each("battery.record+save readings=\(count)", count: count > 5_000 ? 1 : 5) {
                history.record([reading], at: .now, state: .inUse)
                store.save(history)
            }
            Stress.each("battery.load readings=\(count)") { _ = store.load() }
            let size = (try? Data(contentsOf: store.fileURL).count) ?? 0
            Stress.report("battery.file readings=\(count)", ["KB": Double(size) / 1_024])
        }
        let history = Self.history(readings: 2_000)
        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]) { store.save(history) }
    }

    /// Everything the Battery page works out from the log each time its body runs.
    func testBatteryPageNumbers() {
        for count in [200, 2_000, 6_000] {
            let mouse = Self.history(readings: count).mice[0]
            Stress.each("battery.charges readings=\(count)", count: 5) { _ = mouse.charges }
            Stress.each("battery.report readings=\(count)", count: 3) { _ = mouse.drainReport() }
            for days in [60, 180] {
                Stress.each("battery.estimates days=\(days) readings=\(count)", runs: count > 5_000 ? 1 : 3) { _ = mouse.drainEstimates(days: days) }
            }
        }
        let mouse = Self.history(readings: 2_000).mice[0]
        measure(metrics: [XCTClockMetric(), XCTCPUMetric()]) { _ = mouse.drainReport() }
    }

    /// What the estimate chart shows, number for number, so a faster way to work it out can be held against it.
    func testEstimateFingerprint() {
        var text = ""
        for count in [0, 9, 40, 200, 2_000] {
            for (days, use) in [(30, 3), (60, 7), (180, 30)] {
                let end = Date(timeIntervalSince1970: 1_797_000_000)
                for estimate in StressModelTests.history(readings: count, endingAt: end).mice[0].drainEstimates(days: days, useDays: use, now: end) {
                    let report = estimate.report
                    for value in [estimate.day.timeIntervalSince1970, Double(report.steps), report.inUsePerHour, report.idlePerHour, report.useHoursPerDay, report.totalInUse, report.totalIdle] {
                        text += String(value.bitPattern, radix: 16)
                    }
                }
            }
        }
        let sum = text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        print("STRESS\tbattery.estimates fingerprint\t\(text.count) digits\t\(String(sum, radix: 16))")
    }

    // MARK: Pairs, search, text

    func testPairLibraryWithThousandsOfPairs() throws {
        for count in [10, 100, 1_000, 5_000] {
            let defaults = Stress.defaults(self)
            let pairs = (0..<count).map { PointerPair.custom(name: "Pair \($0)", outline: RGBA(red: Double($0 % 255) / 255, green: 0.2, blue: 0.4), fill: RGBA(red: 0.1, green: Double($0 / 255 % 255) / 255, blue: 0.9)) }
            defaults.set(try JSONEncoder().encode(pairs), forKey: "customPairs")
            var library = PairLibrary(defaults: defaults)
            let last = try XCTUnwrap(library.custom.last)
            Stress.each("pairs.init custom=\(count)", runs: 3) { _ = PairLibrary(defaults: defaults) }
            Stress.each("pairs.hide custom=\(count)", count: 2, runs: 3) { library.setHidden(!library.hiddenIDs.contains(last.id), id: last.id) }
            Stress.each("pairs.match-none custom=\(count)", count: 3, runs: 3) { _ = library.pair(matching: RGBA(red: 0.123, green: 0.456, blue: 0.789), fill: last.fill) }
        }
    }

    func testSearchAndText() {
        let typed = ["p", "po", "poi", "pointer", "pointer size", "zoom lens", "zzzz"]
        Stress.each("search.keystroke", count: 20) { _ = SettingsSearch.results(for: typed.randomElement()!) }
        let release = "## 9.9.9 (2027-01-01)\n\n- **Zoom** now does `more` with [a link](https://example.com).\n- Another line of text.\n\n"
        for count in [30, 3_000] {
            let markdown = String(repeating: release, count: count)
            Stress.each("changelog.parse releases=\(count)", runs: 3) { _ = Changelog(markdown: markdown) }
        }
        let notes = String(repeating: "- **Bold** change with `code` and a [link](https://example.com)\n", count: 500)
        Stress.each("notes.render lines=500", runs: 3) { _ = ReleaseNotesView.rendered(notes) }
        Stress.each("notes.cut lines=500", runs: 3) { _ = UpdateChecker.whatsNew(in: notes + "### Downloads\n" + notes) }
    }

    func testBackupRoundTrip() throws {
        let domain = "pointer-colors-stress-backup", defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let folder = URL.temporaryDirectory.appending(path: domain)
        defer { defaults.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: folder) }
        for index in 0..<2_000 { defaults.set("value \(index)", forKey: "key\(index)") }
        BatteryHistoryStore(defaults: defaults, folder: folder).save(Self.history(readings: 2_000))
        let backup = SettingsBackup(defaults: defaults, domain: domain, historyFolder: folder)
        var data = Data()
        Stress.each("backup.export keys=2000 readings=2000", runs: 3) { data = (try? backup.export(launchAtLogin: false)) ?? Data() }
        Stress.each("backup.restore keys=2000", runs: 3) { _ = try? backup.restore(from: data) }
        XCTAssertEqual(defaults.string(forKey: "key1999"), "value 1999")
    }

    // MARK: Each mouse event

    func testEventLogic() throws {
        var double = MagicMouseDoubleTap(window: 0.5), time = 0.0
        Stress.each("touch.frame", count: 50_000) { time += 0.008; _ = double.frame(fingers: Int(time * 10) % 2, at: time, pointer: .zero, size: 1) }
        var clicks = ClickDebouncer(window: 0.05)
        Stress.each("click.debounce", count: 50_000) { time += 0.03; _ = clicks.press(at: time); _ = clicks.release(at: time + 0.01) }
        var pace = LaserPace()
        Stress.each("laser.pace 1000Hz", count: 20_000) { time += 0.001; _ = pace.share(at: CGPoint(x: time * 100, y: 0), time: time) }
        let worker = HoverFocusWorker()
        Stress.each("hover.observe", count: 20_000) { worker.observe(CGPoint(x: 5, y: 5), at: CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)) }
        let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 3, wheel2: 1, wheel3: 0))
        scroll.setIntegerValueField(.scrollWheelEventScrollPhase, value: 2)
        var swipes = SwipeNavigation()
        Stress.each("swipe.handle", count: 20_000) { _ = swipes.handle(scroll) }
    }

    /// The questions the app asks macOS as the pointer moves, scrolls or crosses to another display.
    func testSystemCalls() {
        let mouse = NSEvent.mouseLocation, top = NSScreen.screens.first?.frame.maxY ?? 0
        let point = CGPoint(x: mouse.x, y: top - mouse.y), zooms = DisplayZooms()
        Stress.each("system.NSScreen.screens", count: 2_000) { _ = NSScreen.screens }
        Stress.each("system.ScreenLayout.current", count: 500) { _ = ScreenLayout.current }
        Stress.each("system.DisplayInfo.current", count: 100) { _ = DisplayInfo.current() }
        Stress.each("system.zoomUnderPointer", count: 500) { _ = zooms.isZoomedUnderPointer }
        Stress.each("system.windowNumber", count: 50) { _ = NSWindow.windowNumber(at: mouse, belowWindowWithWindowNumber: 0) }
        Stress.each("system.findWindow", count: 50) { _ = WindowFocus.shared.window(at: point) }
        Stress.each("system.windowListOwner", count: 10) { _ = WindowServer.owner(at: point) }
        let window = NSWindow.windowNumber(at: mouse, belowWindowWithWindowNumber: 0)
        Stress.each("system.pointerTarget", count: 20) { _ = PointerTarget(windowNumber: window) }
        Stress.each("system.cursorScale", count: 200) { _ = UniversalAccessCore.shared.shownCursorScale() }
        let mice = MouseTracking()
        Stress.each("system.batteryReadings", count: 3) { _ = mice.batteryReadings() }
    }

    /// Without Full Disk Access every pointer setting goes through Apple's `defaults` tool, which the
    /// main thread waits for. Written to a domain of the test's own, with the same call.
    func testDefaultsToolOnTheMainThread() {
        let domain = "com.pointercolors.stress"
        defer { _ = DefaultsTool.delete("scale", domain: domain); _ = DefaultsTool.delete("color", domain: domain) }
        Stress.each("defaultsTool.number", count: 2, runs: 5) { _ = DefaultsTool.write("scale", number: 2.5, domain: domain) }
        Stress.each("defaultsTool.pair (2 colors + 1 check)", runs: 5) {
            _ = DefaultsTool.write("color", color: PointerPair.featured.outline, domain: domain)
            _ = DefaultsTool.write("color", color: PointerPair.featured.fill, domain: domain)
            _ = DefaultsTool.write("scale", number: 2.5, domain: domain)
        }
    }

    /// The longest the main thread stands still, with a beat every 2 ms, while `work` runs.
    private func longestGap(_ work: () async -> Void) async -> Double {
        var last = DispatchTime.now().uptimeNanoseconds, longest: UInt64 = 0
        let beat = Timer(timeInterval: 0.002, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now = DispatchTime.now().uptimeNanoseconds
                longest = max(longest, now - last)
                last = now
            }
        }
        RunLoop.main.add(beat, forMode: .common)
        try? await Task.sleep(for: .milliseconds(50))
        longest = 0
        await work()
        try? await Task.sleep(for: .milliseconds(20))
        beat.invalidate()
        return Double(longest) / 1e6
    }

    /// The two jobs that hold up the main thread today, there and then on another thread.
    func testMainThreadGaps() async throws {
        nonisolated(unsafe) let image = try XCTUnwrap(Self.desktopLikePicture(width: 3_840, height: 2_160))
        Stress.report("gap.nothing", ["longest_ms": await longestGap {}])
        Stress.report("gap.4K screenshot PNG on the main thread", ["longest_ms": await longestGap { Self.encodePNG(image) }])
        let folder = URL.temporaryDirectory.appending(path: "pointer-colors-stress-shots", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = PointerHighlight(defaults: Stress.defaults(self))
        (settings.laserShotOn, settings.laserShotCopies, settings.laserShotSaves) = (true, false, true)
        settings.laserShotFolder = folder.path(percentEncoded: false)
        let shot = try XCTUnwrap(LaserShot(settings: settings, area: CGRect(x: 0, y: 0, width: 10, height: 10), overlayWindows: []))
        Stress.report("gap.4K screenshot, as the app saves it", ["longest_ms": await longestGap { try? await LaserShotDeliveries.shared.add(image) { try shot.handOver($0) } }])
        Stress.report("gap.pair through defaults on the main thread", ["longest_ms": await longestGap { Self.writePair() }])
        Stress.report("gap.pair through defaults elsewhere", ["longest_ms": await longestGap { await Task.detached { Self.writePair() }.value }])
        _ = DefaultsTool.delete("scale", domain: Self.testDomain)
        _ = DefaultsTool.delete("color", domain: Self.testDomain)
    }

    nonisolated private static let testDomain = "com.pointercolors.stress"

    nonisolated private static func encodePNG(_ image: CGImage) {
        _ = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// The three runs of Apple's `defaults` tool that applying a pair takes without Full Disk Access.
    nonisolated private static func writePair() {
        let color = RGBA(red: 0.1, green: 0.2, blue: 0.3)
        _ = DefaultsTool.write("color", color: color, domain: testDomain)
        _ = DefaultsTool.write("color", color: color, domain: testDomain)
        _ = DefaultsTool.write("scale", number: 2.5, domain: testDomain)
    }

    // MARK: Screenshots

    /// Turning a laser screenshot into a PNG, which runs on the main thread.
    func testScreenshotEncoding() throws {
        for (width, height) in [(1_200, 800), (3_840, 2_160)] {
            let image = try XCTUnwrap(Self.desktopLikePicture(width: width, height: height))
            var size = 0
            Stress.each("shot.png \(width)x\(height)", runs: 3) {
                size = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.count ?? 0
            }
            Stress.report("shot.size \(width)x\(height)", ["KB": Double(size) / 1_024])
        }
    }

    /// Text, flat panels and a photo-like gradient with noise, as a screen has.
    static func desktopLikePicture(width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt32.self) else { return nil }
        var seed: UInt32 = 7
        for index in 0..<(width * height) {
            let (x, y) = (index % width, index / width)
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = x > width * 2 / 3 ? seed >> 28 : 0
            pixels[index] = 0xFF00_0000 | (UInt32(x * 200 / width) + noise) << 16 | (UInt32(y * 200 / height) + noise) << 8 | (90 + noise)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.white]
        for line in 0..<(height / 30) { ("Line \(line) of ordinary text in a window, over and over again" as NSString).draw(at: CGPoint(x: 40, y: line * 30), withAttributes: attributes) }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    // MARK: Updates

    /// Fifty checks at once against a server that is slow, offline, or answers with nonsense.
    func testUpdateChecksOnABadNetwork() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BadNetwork.self]
        let checker = UpdateChecker(session: URLSession(configuration: configuration))
        let before = Stress.Usage.now(), start = Date.now
        let results = await withTaskGroup(of: UpdateChecker.Result.self) { group in
            for _ in 0..<50 { group.addTask { await checker.check() } }
            var all: [UpdateChecker.Result] = []
            for await result in group { all.append(result) }
            return all
        }
        let failed = results.filter { if case .failed = $0 { true } else { false } }.count
        Stress.report("update.checks at once=50", ["seconds": Date.now.timeIntervalSince(start), "cpu_ms": Stress.Usage.now().cpu - before.cpu,
                                                   "failed_cleanly": Double(failed)])
        XCTAssertEqual(failed, 50, "Every bad answer ends as a failure with a reason, never a crash or a hang")
    }

    /// An hour of checks, one a minute, with a year of readings behind them and no level changing: what reaches the disk.
    func testAnHourOfBatteryChecks() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "pointer-colors-stress-hour", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = BatteryHistoryStore(defaults: Stress.defaults(self), folder: folder)
        func hour(_ name: String, _ save: (BatteryHistory) -> Void) {
            var history = Self.history(readings: 2_000), bytes = 0
            store.save(history)
            let start = Stress.Usage.now()
            for minute in 1...60 {
                guard let mouse = history.mice.first, let last = mouse.readings.last else { return XCTFail("No readings") }
                history.record([MouseBatteryReading(id: mouse.id, name: mouse.name, level: last.level, isCharging: last.isCharging)],
                               at: mouse.checkedAt + Double(minute) * 60, state: .inUse)
                save(history)
                let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
                let newest = files.max { Self.changed($0) < Self.changed($1) }
                bytes += newest.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
            }
            let used = Stress.Usage.now()
            Stress.report("battery.an hour of checks, \(name)", ["written_KB": Double(bytes) / 1_024, "cpu_ms": used.cpu - start.cpu, "Minstr": used.instructions - start.instructions])
        }
        hour("the whole history each time") { store.save($0) }
        hour("the latest readings") { XCTAssertTrue(store.saveLatest(of: $0)) }
    }

    private static func changed(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }

    /// Picking a pair without Full Disk Access: each color is a run of Apple's `defaults` tool, and so was asking macOS afterwards
    /// whether the app may write at all. On settings of the test's own, never the pointer's.
    func testApplyingThroughTheDefaultsTool() {
        let domain = "pointer-colors-stress-apply", color = RGBA(red: 0.25, green: 0.5, blue: 0.75)
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        func write(_ key: String) { XCTAssertTrue(DefaultsTool.write(key, color: color, domain: domain)) }
        Stress.each("pair.applied, then asked", runs: 5) { write("outline"); write("fill"); XCTAssertTrue(DefaultsTool.write("size", number: 1, domain: domain)) }
        Stress.each("pair.applied", runs: 5) { write("outline"); write("fill") }
    }
}

/// Answers a third of requests with nonsense, a third with an error, and a third not at all for a while.
private final class BadNetwork: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) private static var count = 0
    private static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let turn = Self.lock.withLock { Self.count += 1; return Self.count % 3 }
        guard turn != 0 else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let status = turn == 1 ? 200 : 503
        if turn == 2 { Thread.sleep(forTimeInterval: 0.05) }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{not json".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
