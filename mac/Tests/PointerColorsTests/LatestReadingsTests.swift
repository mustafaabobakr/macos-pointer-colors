import Foundation
import Testing
@testable import PointerColors

/// Checks that change no level are saved in a small file of their own. Read back, the history has to be exactly what writing the whole
/// file at every check gave, whenever the app stops.
@Suite("Latest readings")
struct LatestReadingsTests {
    /// A store in a folder of its own, which goes when it does.
    private final class Place {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LatestReadingsTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let defaults: UserDefaults
        let name = "LatestReadingsTests-\(UUID().uuidString)"
        init() { defaults = UserDefaults(suiteName: name)! }
        deinit { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        var store: BatteryHistoryStore { BatteryHistoryStore(defaults: defaults, folder: folder) }
        var latest: URL { folder.appending(path: "battery-history-latest.json") }
        func copied() throws -> Place {
            let copy = Place()
            try FileManager.default.copyItem(at: folder, to: copy.folder)
            return copy
        }
    }

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return state ^ (state >> 31) }
    }

    /// Saves the way the app does.
    private func save(_ history: BatteryHistory, _ shape: inout [String: Int], to store: BatteryHistoryStore) {
        if history.shape == shape, store.saveLatest(of: history) { return }
        store.save(history)
        shape = history.shape
    }

    @Test(arguments: [1, 2, 3, 4])
    func `After any check, both files together read as the whole file did`(seed: UInt64) throws {
        var random = Random(state: seed), history = BatteryHistory(), shape: [String: Int] = [:], small = 0
        let new = Place(), old = Place()
        var now = Date(timeIntervalSince1970: 1_790_000_000.37), levels = ["a": 80, "b": 55]
        for step in 0..<400 {
            // A check a minute, sometimes after a sleep, and once in a while with the clock set back.
            now += step % 97 == 96 ? -4_000.5 : Double.random(in: 0..<1, using: &random) < 0.05 ? 20_000.25 : 60.01
            let charging = (step / 60) % 3 == 2
            for id in levels.keys where Int.random(in: 0..<12, using: &random) == 0 { levels[id]! = min(max(levels[id]! + (charging ? 3 : -1), 1), 100) }
            let ids = step < 30 ? ["a"] : step % 41 == 0 ? ["b"] : ["a", "b"]
            history.record(ids.map { MouseBatteryReading(id: $0, name: step < 200 ? "Mouse" : "Renamed", level: levels[$0]!, isCharging: charging && $0 == "a") },
                           at: now, state: Bool.random(using: &random) ? .inUse : .idle)
            save(history, &shape, to: new.store)
            old.store.save(history)
            if FileManager.default.fileExists(atPath: new.latest.path) { small += 1 }
            // As if the app had crashed right here, and as a settings export made now.
            #expect(new.store.data.flatMap(read) == old.store.data.flatMap(read), "export, step \(step)")
            #expect(try new.copied().store.load() == old.copied().store.load(), "crash, step \(step)")
        }
        #expect(small > 200, "Most checks wrote only the small file")
        new.store.merge()
        #expect(!FileManager.default.fileExists(atPath: new.latest.path))
        #expect(new.store.load() == old.store.load())
    }

    private func read(_ data: Data) -> BatteryHistory? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(BatteryHistory.self, from: data)
    }

    private func drained(_ levels: [Int]) -> BatteryHistory {
        var history = BatteryHistory()
        for (hour, level) in levels.enumerated() {
            history.record([MouseBatteryReading(id: "a", name: "Mouse", level: level)], at: Date(timeIntervalSince1970: Double(hour) * 3_600), state: .inUse)
        }
        return history
    }

    /// Without a clock set back, the file people open is the same to the byte.
    @Test func `Quitting leaves the same file as before`() {
        let new = Place(), old = Place()
        var history = drained([90, 80, 70]), shape: [String: Int] = [:]
        save(history, &shape, to: new.store)
        for minute in 1...5 {
            history.record([MouseBatteryReading(id: "a", name: "Mouse", level: 70)], at: Date(timeIntervalSince1970: 7_200 + Double(minute) * 60), state: .idle)
            save(history, &shape, to: new.store)
            old.store.save(history)
        }
        #expect(FileManager.default.fileExists(atPath: new.latest.path))
        new.store.merge()
        #expect(new.store.data == old.store.data)
    }

    @Test func `Readings that belong to an older file are left out`() throws {
        let place = Place()
        place.store.save(drained([90, 80, 70]))
        var later = drained([90, 80, 70])
        later.record([MouseBatteryReading(id: "a", name: "Mouse", level: 70)], at: Date(timeIntervalSince1970: 9_000), state: .idle)
        #expect(place.store.saveLatest(of: later))
        let stale = try Data(contentsOf: place.latest)
        // The whole file is written again, as by an import, and the small one left behind by a crash in between.
        place.store.save(drained([60, 50, 40]))
        try stale.write(to: place.latest)
        #expect(place.store.load() == drained([60, 50, 40]))
        #expect(!FileManager.default.fileExists(atPath: place.latest.path))
    }

    @Test func `A small file that can't be read loses nothing else`() throws {
        let place = Place()
        place.store.save(drained([90, 80]))
        try Data("not json".utf8).write(to: place.latest)
        #expect(place.store.data.flatMap(read) == drained([90, 80]))
        #expect(place.store.load() == drained([90, 80]))
    }

    @Test func `Clearing the history clears both`() {
        let place = Place()
        place.store.save(drained([90, 80]))
        #expect(place.store.saveLatest(of: drained([90, 80])))
        place.store.save(BatteryHistory())
        #expect(place.store.load() == BatteryHistory())
        #expect(!FileManager.default.fileExists(atPath: place.latest.path))
    }

    @Test func `With no file to go on from, the whole history has to be saved`() {
        #expect(!Place().store.saveLatest(of: drained([90])))
    }
}
