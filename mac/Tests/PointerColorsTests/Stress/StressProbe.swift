import AppKit
import IOKit
import XCTest
@testable import PointerColors

/// Measures what a stress scenario costs this process, the window server and the graphics chip.
///
/// The stress tests are skipped in a normal test run. Run them in Release, one class at a time so
/// they don't disturb each other (see docs/perf/stress-test-2027-01-02/stress-report.md):
///
///     POINTER_STRESS=1 swift test -c release -Xswiftc -enable-testing --filter StressModelTests
///
/// They use settings of their own, or put back the test runner's, and never change the real pointer's colors. Only
/// StressMovesTests touches the mouse: it nudges the pointer by a point, and only when asked to. Every result is printed
/// as a line starting with STRESS, tab separated.
@MainActor
enum Stress {
    static func require() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["POINTER_STRESS"] != nil, "Set POINTER_STRESS=1 to run")
    }

    /// This process's counters since it started.
    struct Usage {
        var cpu = 0.0, instructions = 0.0, energy = 0.0, footprint = 0.0, peak = 0.0, gpu = 0.0, windowServer = 0.0

        /// `system` also reads the graphics chip's and the window server's time, which takes a few milliseconds.
        static func now(system: Bool = false) -> Usage {
            var info = rusage_info_v6()
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
            }
            var base = mach_timebase_info()
            mach_timebase_info(&base)
            let ticks = Double(base.numer) / Double(base.denom)
            var usage = Usage()
            usage.cpu = Double(info.ri_user_time + info.ri_system_time) * ticks / 1e6
            usage.instructions = Double(info.ri_instructions) / 1e6
            usage.energy = Double(info.ri_energy_nj) / 1e6
            usage.footprint = Double(info.ri_phys_footprint) / 1_048_576
            usage.peak = Double(info.ri_lifetime_max_phys_footprint) / 1_048_576
            if system {
                usage.gpu = gpuMilliseconds(of: ["pid \(getpid()),", ", WindowServer"])
                usage.windowServer = windowServerMilliseconds()
            }
            return usage
        }
    }

    /// Prints one result: `name`, then named numbers.
    static func report(_ name: String, _ values: KeyValuePairs<String, Double>) {
        let line = values.map { "\($0.key)=\(String(format: $0.value.magnitude < 10 ? "%.4f" : "%.1f", $0.value))" }.joined(separator: "\t")
        print("STRESS\t\(name)\t\(line)")
    }

    /// Runs `body` `count` times in each of `runs` rounds and reports the middle round, per call.
    @discardableResult
    static func each(_ name: String, count: Int = 1, runs: Int = 5, _ body: () -> Void) -> Double {
        var rounds: [(wall: Double, usage: Usage)] = []
        for _ in 0..<runs {
            let before = Usage.now(), start = DispatchTime.now().uptimeNanoseconds
            autoreleasepool { for _ in 0..<count { body() } }
            let wall = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            let after = Usage.now()
            var used = Usage()
            (used.cpu, used.instructions, used.energy) = (after.cpu - before.cpu, after.instructions - before.instructions, after.energy - before.energy)
            rounds.append((wall, used))
        }
        let middle = rounds.sorted { $0.wall < $1.wall }[runs / 2], n = Double(count)
        report(name, ["wall_ms": middle.wall / n, "cpu_ms": middle.usage.cpu / n, "Minstr": middle.usage.instructions / n,
                      "energy_mJ": middle.usage.energy / n])
        return middle.wall / n
    }

    /// Runs `body` and reports everything it used in total, with the rates per second.
    @discardableResult
    static func scene(_ name: String, _ body: () -> Void) -> Usage {
        let before = Usage.now(system: true), start = DispatchTime.now().uptimeNanoseconds
        body()
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        let after = Usage.now(system: true)
        report(name, ["seconds": seconds, "app_cpu_pct": (after.cpu - before.cpu) / seconds / 10,
                      "ws_cpu_pct": (after.windowServer - before.windowServer) / seconds / 10,
                      "gpu_ms_s": (after.gpu - before.gpu) / seconds, "app_mW": (after.energy - before.energy) / seconds,
                      "Minstr_s": (after.instructions - before.instructions) / seconds,
                      "foot_MB": after.footprint, "foot_change_MB": after.footprint - before.footprint])
        return after
    }

    /// Lets timers, animations and SwiftUI run.
    static func pump(_ seconds: Double) {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            autoreleasepool {
                if let event = NSApp.nextEvent(matching: .any, until: min(end, Date(timeIntervalSinceNow: 0.004)), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
            }
        }
    }

    /// Waits POINTER_STRESS_HOLD seconds, if set, so `heap`, `footprint` or `leaks` can look at the process.
    static func hold() {
        guard let seconds = ProcessInfo.processInfo.environment["POINTER_STRESS_HOLD"].flatMap(Double.init) else { return }
        // Its process ID, in $TMPDIR/pointer-stress-hold, while it waits.
        let marker = URL.temporaryDirectory.appending(path: "pointer-stress-hold")
        try? Data("\(getpid())".utf8).write(to: marker)
        pump(seconds)
        try? FileManager.default.removeItem(at: marker)
    }

    /// Settings of a test's own, empty at first and emptied when it ends. Numbered from 1 in every run, since macOS keeps
    /// an empty file for each name ever used.
    static func defaults(_ test: XCTestCase) -> UserDefaults {
        suites += 1
        let suite = "pointer-colors-stress-\(suites)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        test.addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private static var suites = 0

    /// Gives `test` the settings of a new user where an AppModel looks for them, which is the test runner's own saved
    /// settings, and puts those back when it ends.
    static func useFreshSettings(during test: XCTestCase) {
        let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let saved = UserDefaults.standard.persistentDomain(forName: domain)
        UserDefaults.standard.removePersistentDomain(forName: domain)
        test.addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: domain)
            if let saved { UserDefaults.standard.setPersistentDomain(saved, forName: domain) }
        }
    }

    // MARK: System counters

    /// Milliseconds of graphics chip time the processes whose creator string holds one of `names` have used.
    nonisolated private static func gpuMilliseconds(of names: [String]) -> Double {
        var accelerators: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators) == KERN_SUCCESS else { return 0 }
        return eachEntry(of: accelerators).reduce(0) { total, accelerator in
            defer { IOObjectRelease(accelerator) }
            var clients: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &clients) == KERN_SUCCESS else { return total }
            return total + eachEntry(of: clients).reduce(0) { $0 + gpuNanoseconds(of: $1, names: names) }
        } / 1e6
    }

    /// What one client of the chip has used, if it's one of `names`. Lets go of the client.
    nonisolated private static func gpuNanoseconds(of client: io_registry_entry_t, names: [String]) -> Double {
        defer { IOObjectRelease(client) }
        func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(client, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        guard let creator = value("IOUserClientCreator") as? String, names.contains(where: creator.contains),
              let usage = value("AppUsage") as? [[String: Any]] else { return 0 }
        return usage.reduce(0) { $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.doubleValue ?? 0) }
    }

    /// Everything left in `iterator`, which is let go of.
    nonisolated private static func eachEntry(of iterator: io_iterator_t) -> [io_registry_entry_t] {
        defer { IOObjectRelease(iterator) }
        return Array(sequence(state: iterator) { iterator in
            let entry = IOIteratorNext(iterator)
            return entry == 0 ? nil : entry
        })
    }

    /// The window server belongs to another user, so its time comes from `ps`, to the hundredth of a second.
    nonisolated private static func windowServerMilliseconds() -> Double {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/bin/ps")
        process.arguments = ["-Aco", "time=,command="]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return 0 }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard let line = text.split(separator: "\n").first(where: { $0.hasSuffix("WindowServer") }),
              let time = line.split(separator: " ").first else { return 0 }
        return time.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) } * 1_000
    }
}
