import Foundation
import ServiceManagement

/// The app's own preferences (not the system pointer settings).
struct AppSettings {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [Key.reapplyAtLaunch: true, Key.iconInPairColors: true, Key.reconnectsMouseOnMenuOpen: true, "tracksBatteryHistory": true, "showsDrainReport": true])
    }

    /// Puts the last applied pair and size back when the app starts.
    var reapplyAtLaunch: Bool {
        get { defaults.bool(forKey: Key.reapplyAtLaunch) }
        nonmutating set { defaults.set(newValue, forKey: Key.reapplyAtLaunch) }
    }

    /// Off shows a monochrome template icon in the menu bar.
    var iconInPairColors: Bool {
        get { defaults.bool(forKey: Key.iconInPairColors) }
        nonmutating set { defaults.set(newValue, forKey: Key.iconInPairColors) }
    }

    /// Opening the menu reconnects a paired Apple mouse or trackpad that isn't connected.
    var reconnectsMouseOnMenuOpen: Bool {
        get { defaults.bool(forKey: Key.reconnectsMouseOnMenuOpen) }
        nonmutating set { defaults.set(newValue, forKey: Key.reconnectsMouseOnMenuOpen) }
    }

    var playSoundOnApply: Bool {
        get { defaults.bool(forKey: Key.playSoundOnApply) }
        nonmutating set { defaults.set(newValue, forKey: Key.playSoundOnApply) }
    }

    /// The system sound played when a pair is applied, by name (see `ApplySound`).
    var applySound: String {
        get { ApplySound.resolved(defaults.string(forKey: Key.applySound)) }
        nonmutating set { defaults.set(ApplySound.resolved(newValue), forKey: Key.applySound) }
    }

    /// How much the Bigger and Smaller pointer shortcuts change the size (see `SizeStep`).
    var sizeShortcutStep: Double {
        get { SizeStep.resolved(defaults.object(forKey: Key.sizeShortcutStep) as? Double) }
        nonmutating set { defaults.set(SizeStep.resolved(newValue), forKey: Key.sizeShortcutStep) }
    }

    /// Shows the app in the Dock and the app switcher, like a regular app.
    var showsInDock: Bool {
        get { defaults.bool(forKey: "showsInDock") }
        nonmutating set { defaults.set(newValue, forKey: "showsInDock") }
    }

    var menuBarVisibility: MenuBarVisibility {
        get { defaults.string(forKey: "menuBarVisibility").flatMap(MenuBarVisibility.init(rawValue:)) ?? .always }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "menuBarVisibility") }
    }

    var batteryDisplay: BatteryDisplay {
        get { defaults.string(forKey: "batteryDisplay").flatMap(BatteryDisplay.init(stored:)) ?? .off }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "batteryDisplay") }
    }

    /// When the mouse's battery shows on the Dock icon, while the app is in the Dock.
    var dockBattery: BatteryDisplay {
        get { defaults.string(forKey: "dockBattery").flatMap(BatteryDisplay.init(stored:)) ?? .off }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "dockBattery") }
    }

    /// When the mouse's battery shows in a small label under the pointer.
    var pointerBattery: BatteryDisplay {
        get { defaults.string(forKey: "pointerBattery").flatMap(BatteryDisplay.init(stored:)) ?? .off }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "pointerBattery") }
    }

    /// Records each mouse's charges, to see how long they last.
    var tracksBatteryHistory: Bool {
        get { defaults.bool(forKey: "tracksBatteryHistory") }
        nonmutating set { defaults.set(newValue, forKey: "tracksBatteryHistory") }
    }

    /// Shows what the measured drops say about where the battery goes, with tips.
    var showsDrainReport: Bool {
        get { defaults.bool(forKey: "showsDrainReport") }
        nonmutating set { defaults.set(newValue, forKey: "showsDrainReport") }
    }

    /// When the drain report suggests switching the mouse off while away.
    var idleTipThreshold: IdleTipThreshold {
        get { defaults.string(forKey: "idleTipThreshold").flatMap(IdleTipThreshold.init(rawValue:)) ?? .above25 }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "idleTipThreshold") }
    }

    /// Kept in its own file rather than the defaults, so it survives every update.
    var batteryHistory: BatteryHistory {
        get { BatteryHistoryStore(defaults: defaults).load() }
        nonmutating set { BatteryHistoryStore(defaults: defaults).save(newValue) }
    }

    /// Saves a check that changed no level, in a small file of its own. False when the history has to be saved whole.
    func saveLatestReadings(of history: BatteryHistory) -> Bool { BatteryHistoryStore(defaults: defaults).saveLatest(of: history) }

    /// Puts the checks saved that way into the history's own file.
    func mergeBatteryHistory() { BatteryHistoryStore(defaults: defaults).merge() }

    var textSize: TextSize {
        get { defaults.string(forKey: Key.textSize).flatMap(TextSize.init(rawValue:)) ?? .automatic }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.textSize) }
    }

    /// Recorded global shortcuts. Empty by default: nothing is assigned until the user records one.
    var shortcuts: [ShortcutAction: KeyCombo] {
        get {
            guard let data = defaults.data(forKey: Key.shortcuts),
                  let raw = try? JSONDecoder().decode([String: KeyCombo].self, from: data) else { return [:] }
            return Dictionary(uniqueKeysWithValues: raw.compactMap { key, combo in
                ShortcutAction(rawValue: key).map { ($0, combo) }
            })
        }
        nonmutating set {
            let raw = Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value) })
            defaults.set(try? JSONEncoder().encode(raw), forKey: Key.shortcuts)
        }
    }

    /// Switch pairs when macOS changes between light and dark appearance.
    var followsAppearance: Bool {
        get { defaults.bool(forKey: Key.followsAppearance) }
        nonmutating set { defaults.set(newValue, forKey: Key.followsAppearance) }
    }

    var lightPairID: String {
        get { defaults.string(forKey: Key.lightPairID) ?? PointerPair.macOSLight.id }
        nonmutating set { defaults.set(newValue, forKey: Key.lightPairID) }
    }

    var darkPairID: String {
        get { defaults.string(forKey: Key.darkPairID) ?? PointerPair.macOSDark.id }
        nonmutating set { defaults.set(newValue, forKey: Key.darkPairID) }
    }

    /// Use a different pointer size on each display.
    var perDisplaySizes: Bool {
        get { defaults.bool(forKey: Key.perDisplaySizes) }
        nonmutating set { defaults.set(newValue, forKey: Key.perDisplaySizes) }
    }

    /// Pointer size per display, keyed by the display's UUID.
    var displaySizes: [String: Double] {
        get { defaults.dictionary(forKey: Key.displaySizes) as? [String: Double] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: Key.displaySizes) }
    }

    /// Let each display have its own pair.
    var perDisplayColors: Bool {
        get { defaults.bool(forKey: "perDisplayColors") }
        nonmutating set { defaults.set(newValue, forKey: "perDisplayColors") }
    }

    /// Pair id per display UUID; displays not listed use the main pair.
    var displayPairs: [String: String] {
        get { defaults.dictionary(forKey: "displayPairs") as? [String: String] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: "displayPairs") }
    }

    /// Let each app have its own pair.
    var perAppColors: Bool {
        get { defaults.bool(forKey: "perAppColors") }
        nonmutating set { defaults.set(newValue, forKey: "perAppColors") }
    }

    /// What makes an app's own pair apply. Defaults to the pointer being over the app.
    var appRuleTrigger: AppRuleTrigger {
        get { defaults.string(forKey: "appRuleTrigger").flatMap(AppRuleTrigger.init(rawValue:)) ?? .pointer }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "appRuleTrigger") }
    }

    /// Pair id per app bundle id.
    var appPairs: [String: String] {
        get { defaults.dictionary(forKey: "appPairs") as? [String: String] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: "appPairs") }
    }

    /// The version "Skip This Version" was chosen for. Automatic checks don't offer it again.
    var skippedUpdateVersion: String? {
        get { defaults.string(forKey: "skippedUpdateVersion") }
        nonmutating set { defaults.set(newValue, forKey: "skippedUpdateVersion") }
    }

    /// Automatic checks download a new version on their own and install it when the app quits.
    var installsUpdatesAutomatically: Bool {
        get { defaults.bool(forKey: "installsUpdatesAutomatically") }
        nonmutating set { defaults.set(newValue, forKey: "installsUpdatesAutomatically") }
    }

    var lastAppliedPairID: String? {
        get { defaults.string(forKey: Key.lastAppliedPairID) }
        nonmutating set { defaults.set(newValue, forKey: Key.lastAppliedPairID) }
    }

    var lastAppliedScale: Double? {
        get { defaults.object(forKey: Key.lastAppliedScale) as? Double }
        nonmutating set { defaults.set(newValue, forKey: Key.lastAppliedScale) }
    }

    /// Launch at login through the system's login items. Only works from the bundled .app.
    var launchAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    private enum Key {
        static let reapplyAtLaunch = "reapplyAtLaunch"
        static let iconInPairColors = "iconInPairColors"
        static let reconnectsMouseOnMenuOpen = "reconnectsMouseOnMenuOpen"
        static let playSoundOnApply = "playSoundOnApply"
        static let textSize = "textSize"
        static let shortcuts = "shortcuts"
        static let followsAppearance = "followsAppearance"
        static let lightPairID = "lightPairID"
        static let darkPairID = "darkPairID"
        static let perDisplaySizes = "perDisplaySizes"
        static let displaySizes = "displaySizes"
        static let lastAppliedPairID = "lastAppliedPairID"
        static let lastAppliedScale = "lastAppliedScale"
        static let applySound = "applySound"
        static let sizeShortcutStep = "sizeShortcutStep"
    }
}
