import AppKit
import SwiftUI
import XCTest
@testable import PointerColors

/// The menu and every page of Preferences in real windows: how long each takes to come up, what it costs while
/// nobody touches it, fast switching and typing, and what's left in memory after it closes.
///
/// The model is made the way the screenshot tool makes it, so it can't change the real pointer or the mice.
@MainActor
final class StressUITests: XCTestCase {
    private static var shared: AppModel?

    override func setUp() async throws {
        try Stress.require()
        NSApplication.shared.setActivationPolicy(.accessory)
        Stress.useFreshSettings(during: self)
        _ = Self.runsWithoutABundle
    }

    /// Xcode's test runner has a bundle identifier but no app, and asking for notifications there crashes.
    /// Without an identifier the app knows it has no bundle and doesn't ask.
    static let runsWithoutABundle: Void = {
        guard let getter = class_getInstanceMethod(Bundle.self, #selector(getter: Bundle.bundleIdentifier)) else { return }
        typealias Getter = @convention(c) (Bundle, Selector) -> NSString?
        let original = unsafeBitCast(method_getImplementation(getter), to: Getter.self), main = Bundle.main
        let replacement: @convention(block) (Bundle) -> NSString? = { bundle in
            bundle === main ? nil : original(bundle, #selector(getter: Bundle.bundleIdentifier))
        }
        method_setImplementation(getter, imp_implementationWithBlock(replacement))
    }()

    override func tearDown() async throws { NSApplication.shared.windows.forEach { $0.orderOut(nil) } }

    /// Read-only towards the Mac. Its battery history is the one a bare build already has, or a year of made-up readings.
    private func model() -> AppModel {
        if let model = Self.shared { return model }
        // No update check in the middle of a measurement.
        UserDefaults.standard.register(defaults: ["lastUpdateCheck": Date.now])
        let store = BatteryHistoryStore()
        let isNew = !FileManager.default.fileExists(atPath: store.fileURL.path(percentEncoded: false))
        if isNew { store.save(StressModelTests.history(readings: 2_000)) }
        defer { if isNew { try? FileManager.default.removeItem(at: store.fileURL) } }
        CommandLine.arguments.append(ScreenshotRenderer.flag)
        let model = AppModel()
        model.tracksBatteryHistory = false
        _ = model.automation
        CommandLine.arguments.removeAll { $0 == ScreenshotRenderer.flag }
        Self.shared = model
        return model
    }

    /// The same window PreferencesWindow makes, almost clear and without taking the keyboard.
    private func open(_ tab: PreferencesTab) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: PreferencesView(model: model(), tab: tab)))
        window.styleMask.insert(.resizable)
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.02
        window.ignoresMouseEvents = true
        window.level = .floating
        window.setContentSize(CGSize(width: 1_100, height: 900))
        window.orderFrontRegardless()
        return window
    }

    // MARK: Preferences

    func testEveryPageOpenAndLeftAlone() {
        leaveAlone(PreferencesTab.allCases)
    }

    /// Only the pages named in POINTER_STRESS_PAGES, each for longer, to look into with Instruments or `sample`.
    func testPagesNamed() throws {
        let names = ProcessInfo.processInfo.environment["POINTER_STRESS_PAGES"]?.split(separator: ",").map(String.init)
        guard let names else { throw XCTSkip("Set POINTER_STRESS_PAGES=automation,zoom to choose") }
        let tabs = names.compactMap(PreferencesTab.init(rawValue:))
        _ = model()
        for tab in tabs {
            let window = open(tab)
            Stress.pump(1)
            Stress.scene("page.\(tab.rawValue) open for 6 s") { Stress.pump(6) }
            window.close()
            Stress.scene("page.\(tab.rawValue) closed for 4 s") { Stress.pump(4) }
            window.contentViewController = nil
        }
    }

    /// Opens each page, leaves it alone, closes its window the way the app does (the window is kept), and
    /// only then empties it, so no page's cost counts towards the next one's.
    private func leaveAlone(_ tabs: [PreferencesTab]) {
        _ = model()
        for tab in tabs {
            let start = DispatchTime.now().uptimeNanoseconds
            let window = open(tab)
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            Stress.report("page.\(tab.rawValue) opens", ["wall_ms": Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6])
            Stress.pump(1)
            Stress.scene("page.\(tab.rawValue) open, left alone") { Stress.pump(1.2) }
            window.close()
            Stress.pump(0.3)
            Stress.scene("page.\(tab.rawValue) window closed") { Stress.pump(1.2) }
            window.contentViewController = nil
            Stress.pump(0.2)
        }
    }

    /// Opened and closed thirty times, as two windows: kept, like the app does, and made again.
    func testPreferencesMemory() {
        _ = model()
        let start = Stress.Usage.now().footprint
        let kept = open(.general)
        let watcher = find(PreferencesEvents.WatcherView.self, in: kept.contentView)
        Stress.pump(1)
        Stress.report("preferences.opened once", ["foot_change_MB": Stress.Usage.now().footprint - start])
        visitPages(of: kept, watcher: watcher, rounds: 1)
        Stress.report("preferences.every page visited", ["foot_change_MB": Stress.Usage.now().footprint - start])
        visitPages(of: kept, watcher: watcher, rounds: 5)
        Stress.report("preferences.every page visited 5 more times", ["foot_change_MB": Stress.Usage.now().footprint - start])
        kept.close()
        Stress.pump(3)
        Stress.report("preferences.closed, window kept", ["foot_change_MB": Stress.Usage.now().footprint - start])
        Stress.scene("preferences.closed, a setting changes 100 times") {
            for step in 0..<100 { model().highlight.pulseSize = 0.5 + Double(step) * 0.01; model().scale = 1 + Double(step) * 0.01; Stress.pump(0.01) }
        }
        kept.contentViewController = nil
        Stress.pump(3)
        Stress.report("preferences.closed, window emptied", ["foot_change_MB": Stress.Usage.now().footprint - start])
        Stress.hold()
        Stress.scene("preferences.emptied, a setting changes 100 times") {
            for step in 0..<100 { model().highlight.pulseSize = 0.5 + Double(step) * 0.01; model().scale = 1 + Double(step) * 0.01; Stress.pump(0.01) }
        }
    }

    /// Every page visited, then the window closed and let go of, to hold against keeping it.
    func testPreferencesVisitedThenLetGo() {
        _ = model()
        let start = Stress.Usage.now().footprint
        autoreleasepool {
            let window = open(.general)
            Stress.pump(1)
            visitPages(of: window, watcher: find(PreferencesEvents.WatcherView.self, in: window.contentView), rounds: 1)
            Stress.report("preferences.every page visited (let go)", ["foot_change_MB": Stress.Usage.now().footprint - start])
            window.close()
        }
        Stress.pump(3)
        Stress.report("preferences.closed and let go", ["foot_change_MB": Stress.Usage.now().footprint - start])
    }

    /// Five windows opened, closed and let go of: nothing of them should be left.
    func testPreferencesLetGo() {
        _ = model()
        let hosts = NSHashTable<NSView>.weakObjects(), windows = NSHashTable<NSWindow>.weakObjects()
        for tab in [PreferencesTab.shortcuts, .pairs, .ring, .speed, .about] {
            autoreleasepool {
                let window = open(tab)
                Stress.pump(0.4)
                windows.add(window)
                if let host = window.contentView { hosts.add(host) }
                window.close()
                window.contentViewController = nil
            }
            Stress.pump(0.2)
            Stress.report("preferences.let go after \(tab.rawValue)", ["views_alive": Double(hosts.allObjects.count), "windows_alive": Double(windows.allObjects.count),
                                                                       "foot_MB": Stress.Usage.now().footprint])
        }
        Stress.hold()
    }

    /// Opens every page through the sidebar's search, as typing its name and Return does, then goes back and forward.
    private func visitPages(of window: NSWindow, watcher: PreferencesEvents.WatcherView?, rounds: Int) {
        guard let field = find(NSTextField.self, in: window.contentView, where: { $0.isEditable }) else { return XCTFail("No search field") }
        window.makeFirstResponder(field)
        guard let editor = window.fieldEditor(true, for: field) as? NSTextView else { return XCTFail("No editor") }
        for _ in 0..<rounds {
            for tab in PreferencesTab.allCases {
                editor.selectAll(nil)
                editor.insertText(tab.name, replacementRange: editor.selectedRange())
                Stress.pump(0.08)
                _ = watcher?.handlers?.openResult()
                Stress.pump(0.12)
            }
        }
    }

    /// Typing and deleting in search as fast as the field takes it, opening what it finds.
    func testTypingAndSwitching() throws {
        let window = open(.general)
        Stress.pump(0.8)
        let field = try XCTUnwrap(find(NSTextField.self, in: window.contentView) { $0.isEditable }, "The sidebar has a search field")
        let watcher = try XCTUnwrap(find(PreferencesEvents.WatcherView.self, in: window.contentView))
        window.makeFirstResponder(field)
        let editor = try XCTUnwrap(window.fieldEditor(true, for: field) as? NSTextView)
        var keys = 0.0, switches = 0.0
        Stress.scene("search.typing 200 keys") {
            keys = longest(of: 200, in: window, pause: 0.004) { index in
                let letter = index % 8
                if letter < 5 { editor.insertText(String(Array("zoomp")[letter]), replacementRange: editor.selectedRange()) } else { editor.deleteBackward(nil) }
            }
        }
        Stress.report("search.longest key", ["wall_ms": keys])
        // Open each page once, then race through them.
        for name in ["pairs", "automation", "ring", "pulse", "laser", "zoom", "battery", "shortcuts"] {
            editor.selectAll(nil)
            editor.insertText(name, replacementRange: editor.selectedRange())
            Stress.pump(0.15)
            _ = watcher.handlers?.openResult()
            Stress.pump(0.25)
        }
        Stress.scene("pages.switched 100 times") {
            switches = longest(of: 100, in: window, pause: 0.01) { index in
                if index / 8 % 2 == 0 { watcher.handlers?.back() } else { watcher.handlers?.forward() }
            }
        }
        Stress.report("pages.longest switch", ["wall_ms": switches])
        window.close()
    }

    /// Every search result opened from another page, with everything switched off, so many cards they point at are hidden: how far down
    /// each leaves its page. Two versions of the app should print the same lines.
    func testWhereSearchResultsLead() throws {
        let model = model()
        (model.highlight.pulseOn, model.highlight.laserOn, model.highlight.showsRing, model.highlight.shrinksOnPress) = (false, false, false, false)
        // One setting of every card.
        let all = Dictionary(SettingsSearch.items.map { ($0.anchor ?? "", $0) }) { first, _ in first }.values.sorted { $0.id < $1.id }
        XCTAssertGreaterThan(all.count, 8)
        for result in all {
            let window = open(.about)
            window.setContentSize(CGSize(width: 1_100, height: 520))
            Stress.pump(0.2)
            let field = try XCTUnwrap(find(NSTextField.self, in: window.contentView) { $0.isEditable }), watcher = find(PreferencesEvents.WatcherView.self, in: window.contentView)
            window.makeFirstResponder(field)
            let editor = try XCTUnwrap(window.fieldEditor(true, for: field) as? NSTextView)
            editor.insertText(result.title, replacementRange: editor.selectedRange())
            Stress.pump(0.1)
            let found = SettingsSearch.results(for: result.title)
            for _ in 0..<(found.firstIndex { $0.id == result.id } ?? 0) { _ = watcher?.handlers?.moveResult(1) }
            _ = watcher?.handlers?.openResult()
            Stress.pump(0.9)
            let page = scrollViews(in: window.contentView).max { $0.frame.width < $1.frame.width }
            print("SEARCH\t\(result.anchor ?? "-")\tscrolled=\(Int(page?.documentVisibleRect.minY ?? -1))\tof=\(Int(page?.documentView?.frame.height ?? -1))")
            window.close()
            window.contentViewController = nil
        }
    }

    private func scrollViews(in view: NSView?) -> [NSScrollView] {
        guard let view else { return [] }
        return ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollViews(in: $0) }
    }

    /// Does `step` `count` times, drawing after each, and returns the longest one's milliseconds.
    private func longest(of count: Int, in window: NSWindow, pause: Double, _ step: (Int) -> Void) -> Double {
        (0..<count).reduce(0.0) { longest, index in
            let start = DispatchTime.now().uptimeNanoseconds
            step(index)
            window.contentView?.layoutSubtreeIfNeeded()
            CATransaction.flush()
            let taken = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            Stress.pump(pause)
            return max(longest, taken)
        }
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView?, where matches: (T) -> Bool = { _ in true }) -> T? {
        guard let view else { return nil }
        if let found = view as? T, matches(found) { return found }
        for child in view.subviews { if let found = find(type, in: child, where: matches) { return found } }
        return nil
    }

    // MARK: Menu

    func testMenuOpenedAgainAndAgain() {
        let model = model(), start = Stress.Usage.now().footprint
        // Opening the menu looks for a paired mouse over Bluetooth, which macOS allows only inside the app.
        model.reconnectsMouseOnMenuOpen = false
        func show() -> NSPanel {
            let panel = ScreenZoom.makePanel(frame: CGRect(x: 200, y: 100, width: 420, height: 1_000), sharingType: .none)
            panel.alphaValue = 0.02
            panel.contentView = NSHostingView(rootView: MenuContentView(model: model))
            panel.orderFrontRegardless()
            return panel
        }
        var panel: NSPanel? = show()
        Stress.pump(0.5)
        Stress.each("menu.opens", runs: 5) {
            panel?.orderOut(nil)
            panel = show()
            panel?.contentView?.layoutSubtreeIfNeeded()
            CATransaction.flush()
        }
        Stress.scene("menu.left open") { Stress.pump(1.5) }
        Stress.scene("menu.size slider 100 steps") {
            for step in 0..<100 { model.scale = 1 + Double(step) * 0.05; Stress.pump(0.008) }
        }
        for _ in 0..<30 { panel?.orderOut(nil); panel = show(); Stress.pump(0.03) }
        panel?.orderOut(nil)
        panel = nil
        Stress.pump(2)
        Stress.report("menu.after 36 openings", ["foot_change_MB": Stress.Usage.now().footprint - start])
    }
}
