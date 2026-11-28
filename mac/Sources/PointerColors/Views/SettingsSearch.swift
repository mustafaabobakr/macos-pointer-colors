import Foundation

/// One line in the sidebar's search results: a page, or a setting on it that opens the page at
/// its card.
struct SettingsSearchResult: Identifiable, Hashable {
    let tab: PreferencesTab
    /// The card the setting is in; nil for the page itself.
    let anchor: String?
    let title: String
    let symbol: String

    var id: String { "\(tab.rawValue)|\(anchor ?? "")|\(title)" }
    var isPage: Bool { anchor == nil }
}

/// Every setting search can find, by page and card.
@MainActor
enum SettingsSearch {
    /// Each page's matches, page first then its settings, in sidebar order. A page whose name
    /// matches lists all its settings.
    static func results(for query: String) -> [SettingsSearchResult] {
        let words = query.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return PreferencesGroup.allCases.flatMap(\.tabs).flatMap { tab in
            results(on: tab, words: words)
        }
    }

    private static func results(on tab: PreferencesTab, words: [String]) -> [SettingsSearchResult] {
        let settings = items.filter { $0.tab == tab }
        let pageMatches = matches(tab.name, words)
        let found = pageMatches ? settings : settings.filter { matches($0.title, words) }
        guard pageMatches || !found.isEmpty else { return [] }
        return [SettingsSearchResult(tab: tab, anchor: nil, title: tab.name, symbol: tab.symbol)] + found
    }

    private static func matches(_ text: String, _ words: [String]) -> Bool {
        words.allSatisfy { text.localizedStandardContains($0) }
    }

    private static func item(_ tab: PreferencesTab, _ anchor: String, _ title: String, _ symbol: String) -> SettingsSearchResult {
        SettingsSearchResult(tab: tab, anchor: anchor, title: title, symbol: symbol)
    }

    static let items: [SettingsSearchResult] = [
        item(.general, "general.mouse", String(localized: "Reconnect my Apple mouse when I open the menu"), "cursorarrow.motionlines"),
        item(.general, "general.mouse", String(localized: "Reconnect Bluetooth mouse now"), "dot.radiowaves.left.and.right"),
        item(.general, "general.startup", String(localized: "Launch at login"), "power"),
        item(.general, "general.startup", String(localized: "Re-apply my pair when the app starts"), "arrow.clockwise"),
        item(.general, "general.startup", String(localized: "Draw the menu-bar icon in my colors"), "paintpalette"),
        item(.general, "general.startup", String(localized: "Play a sound when a pair is applied"), "speaker.wave.2"),
        item(.general, "general.startup", String(localized: "Sound when a pair is applied"), "music.note"),
        item(.general, "general.menuBar", String(localized: "Show in menu bar"), "menubar.rectangle"),
        item(.general, "general.menuBar", String(localized: "Show in Dock"), "dock.rectangle"),
        item(.appearance, "appearance.theme", String(localized: "Theme"), "circle.lefthalf.filled"),
        item(.appearance, "appearance.menu", String(localized: "Menu glass"), "square.on.square"),
        item(.appearance, "appearance.menu", String(localized: "Menu tint"), "drop"),
        item(.appearance, "appearance.text", String(localized: "Text size"), "textformat.size"),
        item(.appearance, "appearance.icon", String(localized: "App icon"), "app.dashed"),
        item(.general, "general.backup", String(localized: "Back up all settings"), "externaldrive"),
        item(.general, "general.permission", String(localized: "Full Disk Access"), "lock.shield"),
        item(.general, "general.permission", String(localized: "Notifications"), "bell"),
        item(.general, "general.permission", String(localized: "Accessibility"), "accessibility"),
        item(.general, "general.permission", String(localized: "Screen Recording"), "rectangle.dashed.badge.record"),
        item(.general, "general.permission", String(localized: "Bluetooth"), "dot.radiowaves.left.and.right"),
        item(.general, "general.feedback", String(localized: "Send feedback"), "bubble.left.and.text.bubble.right"),
        item(.pairs, "pairs.list", String(localized: "Add custom pair"), "plus"),
        item(.pairs, "pairs.list", String(localized: "Hide pairs from the menu"), "eye.slash"),
        item(.automation, "automation.appearance", String(localized: "Switch pairs with light and dark appearance"), "circle.lefthalf.filled"),
        item(.automation, "automation.apps", String(localized: "Different pair for each app"), "square.grid.2x2"),
        item(.automation, "automation.finding", String(localized: "Shake mouse pointer to locate"), "arrow.left.and.right"),
        item(.automation, "automation.finding", String(localized: "Show pointer location"), "scope"),
        item(.automation, "automation.finding", String(localized: "Pointer location ring length, start and end size"), "timer"),
        item(.automation, "automation.finding", String(localized: "Pointer location line width"), "lineweight"),
        item(.automation, "automation.finding", String(localized: "Time between presses"), "keyboard.badge.ellipsis"),
        item(.automation, "automation.windows", String(localized: "Focus the window under the pointer"), "macwindow"),
        item(.automation, "automation.windows", String(localized: "Hover focus delay"), "timer"),
        item(.automation, "automation.windows", String(localized: "Keys that pause hover focus"), "keyboard"),
        item(.ring, "highlight.ring", String(localized: "Ring around the pointer"), "circle.dashed"),
        item(.ring, "highlight.ring", String(localized: "Ring color, fill and line width"), "paintpalette"),
        item(.pulse, "highlight.pulse", String(localized: "Pulse line width and opacity"), "lineweight"),
        item(.pulse, "highlight.pulse", String(localized: "Ripple waves and gap"), "dot.radiowaves.right"),
        item(.pulse, "highlight.pulse", String(localized: "Frost color, flash and shards"), "snowflake"),
        item(.pulse, "highlight.pulse", String(localized: "Bokeh shapes: pentagon, cross, triangle, pair"), "pentagon"),
        item(.pulse, "highlight.hold", String(localized: "Long presses"), "hand.tap"),
        item(.laser, "highlight.laser", String(localized: "Laser glow, trail opacity and dot fade"), "sun.max"),
        item(.laser, "highlight.laser", String(localized: "Laser look: Classic or GoodNotes glow"), "wand.and.rays"),
        item(.laser, "highlight.laser", String(localized: "Laser outline opacity"), "circle.lefthalf.filled"),
        item(.laser, "highlight.laser", String(localized: "Laser: block clicks while drawing"), "hand.raised"),
        item(.laser, "highlight.laserShot", String(localized: "Laser: screenshot each drawing"), "camera.viewfinder"),
        item(.laser, "highlight.laserShot", String(localized: "Laser screenshots only while zoomed"), "plus.magnifyingglass"),
        item(.laser, "highlight.laserShot", String(localized: "Laser screenshot margin, clipboard, folder and Open in"), "rectangle.dashed"),
        item(.laser, "highlight.laserShot", String(localized: "Screenshots kept by the app: show in Finder or delete"), "photo.stack"),
        item(.laser, "highlight.laserShot", String(localized: "Zoom out after a laser screenshot"), "minus.magnifyingglass"),
        item(.laser, "highlight.laserShot", String(localized: "Laser screenshot of the whole zoom"), "plus.magnifyingglass"),
        item(.press, "highlight.press", String(localized: "Shrink the pointer on click"), "arrow.down.right.and.arrow.up.left"),
        item(.pulse, "highlight.pulse", String(localized: "Pulse and laser color"), "paintpalette"),
        item(.speed, "speed.mouse", String(localized: "Disable pointer acceleration"), "equal.circle"),
        item(.speed, "speed.mouse", String(localized: "Pointer acceleration"), "gauge.with.dots.needle.67percent"),
        item(.speed, "speed.mouse", String(localized: "Pointer speed"), "hare"),
        item(.buttons, "buttons.side", String(localized: "Back and forward in every app"), "arrow.left.arrow.right"),
        item(.buttons, "buttons.apps", String(localized: "Apps with their own back and forward keys"), "app.badge"),
        item(.buttons, "buttons.clicks", String(localized: "Fix accidental double-clicks"), "cursorarrow.click.2"),
        item(.buttons, "buttons.side", String(localized: "Back and forward button numbers"), "arrow.backward.circle"),
        item(.buttons, "buttons.swipe", String(localized: "Swipe sideways to go back and forward"), "hand.draw"),
        item(.buttons, "buttons.swipe", String(localized: "Swipe distance"), "arrow.left.and.right"),
        item(.buttons, "buttons.clicks", String(localized: "Fix double-clicks of the left or both buttons"), "computermouse"),
        item(.zoom, "zoom.magicMouse", String(localized: "Double-tap the Magic Mouse to zoom"), "plus.magnifyingglass"),
        item(.zoom, "zoom.magicMouse", String(localized: "Smart zoom amount, lens and animation"), "circle.dashed"),
        item(.zoom, "zoom.magicMouse", String(localized: "Show zoom when sharing your screen"), "rectangle.inset.filled.and.person.filled"),
        item(.zoom, "zoom.magicMouse", String(localized: "When the pointer moves"), "cursorarrow.motionlines"),
        item(.zoom, "zoom.magicMouse", String(localized: "Scroll to move the zoom"), "hand.draw"),
        item(.zoom, "zoom.magicMouse", String(localized: "Back and forward while zoomed"), "arrow.left.arrow.right"),
        item(.zoom, "zoom.magicMouse", String(localized: "Lens shape"), "square.on.circle"),
        item(.zoom, "zoom.advanced", String(localized: "Lens position"), "rectangle.and.arrow.up.right.and.arrow.down.left"),
        item(.zoom, "zoom.advanced", String(localized: "What the lens shows"), "viewfinder"),
        item(.zoom, "zoom.advanced", String(localized: "Lens grows from"), "arrow.up.left.and.arrow.down.right"),
        item(.zoom, "zoom.magicMouse", String(localized: "Hold the zoom still for the laser"), "scope"),
        item(.zoom, "zoom.advanced", String(localized: "Detect double taps with"), "hand.tap"),
        item(.zoom, "zoom.advanced", String(localized: "Enlarge the picture"), "textformat.size"),
        item(.zoom, "zoom.advanced", String(localized: "Double-tap within"), "timer"),
        item(.zoom, "zoom.advanced", String(localized: "Shortest tap, longest tap, pointer movement during a tap, lightest tap and wait after a flicker"), "hand.tap"),
        item(.zoom, "zoom.native", String(localized: "Let macOS Smart Zoom work in these apps"), "doc.text.magnifyingglass"),
        item(.battery, "battery.show", String(localized: "Next to the menu-bar icon"), "menubar.rectangle"),
        item(.battery, "battery.show", String(localized: "On the Dock icon"), "dock.rectangle"),
        item(.battery, "battery.show", String(localized: "Under the pointer"), "cursorarrow"),
        item(.battery, "battery.show", String(localized: "Label position"), "arrow.down.right.square"),
        item(.battery, "battery.show", String(localized: "When low means below"), "battery.25percent"),
        item(.battery, "battery.low", String(localized: "Low battery"), "battery.25percent"),
        item(.battery, "battery.low", String(localized: "Notification sound"), "speaker.wave.2"),
        item(.battery, "battery.low", String(localized: "Remind me again"), "bell.badge"),
        item(.battery, "battery.health", String(localized: "Wear tip"), "exclamationmark.triangle"),
        item(.battery, "battery.health", String(localized: "Estimate chart"), "chart.xyaxis.line"),
        item(.battery, "battery.health", String(localized: "Battery health"), "chart.line.downtrend.xyaxis"),
        item(.battery, "battery.health", String(localized: "Track each charge"), "chart.bar.xaxis"),
        item(.battery, "battery.health", String(localized: "Drain report"), "lightbulb"),
        item(.shortcuts, "shortcuts.keys", String(localized: "Keyboard shortcuts"), "keyboard"),
        item(.shortcuts, "shortcuts.size", String(localized: "Size change per press"), "plus.forwardslash.minus"),
        item(.about, "about.updates", String(localized: "Check for Updates…"), "arrow.down.circle"),
        item(.about, "about.updates", String(localized: "Install updates automatically"), "arrow.triangle.2.circlepath"),
        item(.about, "about.app", String(localized: "Star on GitHub"), "star"),
    ]
}
