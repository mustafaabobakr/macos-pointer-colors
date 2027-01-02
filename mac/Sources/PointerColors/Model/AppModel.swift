import AppKit
import Observation
import SwiftUI

/// What the menu shows under the pair name.
enum ApplyStatus: Equatable {
    case applied
    case notApplied
    case copied(String)
    case failed(String)

    var message: String {
        switch self {
        case .applied: return String(localized: "Currently applied")
        case .notApplied: return String(localized: "Not applied yet")
        case .copied(let what): return String(localized: "\(what) copied")
        case .failed(let reason): return reason
        }
    }
}

@MainActor
@Observable
final class AppModel {
    private(set) var library = PairLibrary()
    private(set) var appliedPair: PointerPair?
    private(set) var status: ApplyStatus = .notApplied
    private(set) var needsFullDiskAccess = false
    private(set) var launchAtLogin = false
    var selectedID: String
    var scale: Double
    var iconInPairColors: Bool {
        didSet { settings.iconInPairColors = iconInPairColors }
    }
    var reconnectsMouseOnMenuOpen: Bool {
        didSet { settings.reconnectsMouseOnMenuOpen = reconnectsMouseOnMenuOpen }
    }
    let mouseReconnect = BluetoothReconnector()
    var textSize: TextSize {
        didSet { settings.textSize = textSize }
    }
    var showsInDock: Bool {
        didSet { settings.showsInDock = showsInDock; applyDockVisibility(); updateDockBadge() }
    }
    var menuBarVisibility: MenuBarVisibility {
        didSet { settings.menuBarVisibility = menuBarVisibility; MenuBarItem.setVisible(menuBarVisibility == .always) }
    }
    var batteryDisplay: BatteryDisplay {
        didSet { settings.batteryDisplay = batteryDisplay; tracking.refreshBattery() }
    }
    var dockBattery: BatteryDisplay {
        didSet { settings.dockBattery = dockBattery; tracking.refreshBattery() }
    }
    var pointerBattery: BatteryDisplay {
        didSet { settings.pointerBattery = pointerBattery; tracking.refreshBattery() }
    }
    var tracksBatteryHistory: Bool {
        didSet { settings.tracksBatteryHistory = tracksBatteryHistory; tracking.refreshBattery() }
    }
    var showsDrainReport: Bool {
        didSet { settings.showsDrainReport = showsDrainReport }
    }
    var idleTipThreshold: IdleTipThreshold {
        didSet { settings.idleTipThreshold = idleTipThreshold }
    }
    private(set) var batteryHistory: BatteryHistory
    /// The history's shape when it was last saved whole.
    @ObservationIgnored private var savedHistoryShape: [String: Int]
    var theme: AppTheme = .saved {
        didSet { theme.save(); theme.apply() }
    }
    /// The Dock icon's design: the system's choice, or Default or Dark pinned.
    var appIconStyle: AppIconStyle = .saved {
        didSet { appIconStyle.save(); appIconStyle.apply() }
    }
    var menuTint: MenuTint = .saved {
        didSet { menuTint.save() }
    }
    var menuGlass: MenuGlass = .saved {
        didSet { menuGlass.save() }
    }
    /// How much of the menu's tint shows through, until changed.
    static let defaultMenuTintStrength = 0.35
    var menuTintStrength: Double = UserDefaults.standard.object(forKey: "menuTintStrength") as? Double
        ?? AppModel.defaultMenuTintStrength {
        didSet { UserDefaults.standard.set(menuTintStrength, forKey: "menuTintStrength") }
    }

    /// The pair's big picture, hex codes and status at the top of the menu; off by default, since
    /// the previews already show the pair.
    static let defaultMenuShowsCurrentPair = false
    var menuShowsCurrentPair: Bool = UserDefaults.standard.object(forKey: "menuShowsCurrentPair") as? Bool
        ?? AppModel.defaultMenuShowsCurrentPair {
        didSet { UserDefaults.standard.set(menuShowsCurrentPair, forKey: "menuShowsCurrentPair") }
    }

    var menuBackgroundStyle: MenuBackgroundStyle {
        MenuBackgroundStyle(glass: menuGlass, tint: menuTint.color(pointer: selectedPair), tintStrength: menuTintStrength)
    }
    /// Whether macOS itself is in dark mode, kept current for the System theme.
    var systemIsDark = AppTheme.systemIsDark

    /// Always a concrete scheme: SwiftUI keeps the last forced scheme when given nil, so
    /// System resolves to what macOS is showing right now.
    var colorScheme: ColorScheme { theme.colorScheme ?? (systemIsDark ? .dark : .light) }

    /// The factor for the app's own text and layout, resolved for the current main screen.
    var textScale: CGFloat {
        textSize.factor(screenWidth: NSScreen.main?.frame.width ?? 0)
    }

    var updateResult: UpdateChecker.Result?
    var isCheckingForUpdates = false
    var isInstallingUpdate = false
    /// Downloading and checking an update, before it's swapped in.
    var isPreparingUpdate = false
    /// A downloaded, checked copy of a new version, waiting next to the app to be swapped in.
    var preparedUpdate: (version: String, staged: URL)?
    /// The prepared update is swapped in when the app quits.
    var installsUpdateOnQuit = false
    var installsUpdatesAutomatically: Bool {
        didSet { settings.installsUpdatesAutomatically = installsUpdatesAutomatically }
    }
    @ObservationIgnored let updateWindow = UpdateWindowController()
    /// Why the last in-place install failed, until the next check.
    var updateInstallError: String?
    /// The last check that reached GitHub, reused when the menu opens again soon after.
    @ObservationIgnored var lastUpdateCheck: (date: Date, result: UpdateChecker.Result)?
    var shortcuts: [ShortcutAction: KeyCombo] = [:]
    var shortcutConflicts: Set<ShortcutAction> = []

    let settings = AppSettings()
    let hotKeys = HotKeyCenter()
    let highlight = PointerHighlight()
    let battery = BatterySettings()
    let tracking = PointerTracking()
    let buttons = MouseButtons()
    let magicMouseZoom = MagicMouseZoom()
    let hoverFocus = HoverFocus()
    /// Double press of a modifier key shows where the pointer is. Set at the end of `init`.
    @ObservationIgnored private(set) var locator: PointerLocator!
    @ObservationIgnored private var highlightOverlay: HighlightOverlay?
    @ObservationIgnored private var pressShrink: PressShrink?
    private let pointer = SystemPointer()
    @ObservationIgnored private let batteryNotifier = BatteryNotifier()
    @ObservationIgnored private var batteryLabel: PointerBatteryLabel?
    @ObservationIgnored private var automationStore: Automation?

    /// Appearance and per-display rules. Created on first use so it can call back into the model.
    var automation: Automation {
        if let automationStore { return automationStore }
        let created = Automation(settings: settings,
                                 applyPair: { [weak self] id in self?.applyPair(id: id) },
                                 applyScale: { [weak self] size in self?.setScale(size) },
                                 showPair: { [weak self] id in self?.showPair(id: id) },
                                 showDisplay: { [weak self] id, size in self?.showDisplay(pairID: id, scale: size) },
                                 mainPairID: { [weak self] in self?.settings.lastAppliedPairID ?? self?.selectedID })
        automationStore = created
        return created
    }

    init() {
        selectedID = PointerPair.featured.id
        scale = SystemPointer.minimumScale
        iconInPairColors = settings.iconInPairColors
        reconnectsMouseOnMenuOpen = settings.reconnectsMouseOnMenuOpen
        textSize = settings.textSize
        showsInDock = settings.showsInDock
        menuBarVisibility = settings.menuBarVisibility
        batteryDisplay = settings.batteryDisplay
        dockBattery = settings.dockBattery
        pointerBattery = settings.pointerBattery
        tracksBatteryHistory = settings.tracksBatteryHistory
        showsDrainReport = settings.showsDrainReport
        idleTipThreshold = settings.idleTipThreshold
        let history = settings.batteryHistory
        (batteryHistory, savedHistoryShape) = (history, history.shape)
        installsUpdatesAutomatically = settings.installsUpdatesAutomatically
        tracking.onBatteryRead = { [weak self] level in self?.batteryRead(level) }
        battery.onDisplayChange = { [weak self] in self?.showBattery() }
        // Once the app has finished launching, so the Dock tile is there for the first badge.
        DispatchQueue.main.async { [tracking] in tracking.refreshBattery() }
        DispatchQueue.main.async { [theme, appIconStyle] in theme.apply(); appIconStyle.apply() }
        observeSystemAppearance()
        shortcuts = settings.shortcuts
        refreshFromSystem()
        reapplyIfNeeded()
        registerShortcuts()
        automation.applyAppearancePair()
        magicMouseZoom.pairColor = { [weak self] in (self?.menuBarPair ?? .featured).highlightColor }
        highlightOverlay = HighlightOverlay(settings: highlight,
                                            pair: { [weak self] in self?.menuBarPair ?? .featured },
                                            pointerScale: { [weak self] in self?.scale ?? 1 })
        highlightOverlay?.onHold = { [weak magicMouseZoom] in magicMouseZoom?.laserHolds($0) }
        buttons.swipesPaused = { [weak magicMouseZoom] in magicMouseZoom?.stopsSwipeNavigation ?? false }
        highlightOverlay?.zoomedArea = { [weak magicMouseZoom] in magicMouseZoom?.shownArea }
        highlightOverlay?.onShotTaken = { [weak magicMouseZoom] in magicMouseZoom?.laserShotTaken(zoomOut: $0.zoomOut) }
        pressShrink = PressShrink(settings: highlight, pointer: pointer)
        locator = PointerLocator(pair: { [weak self] in self?.menuBarPair ?? .featured },
                                 pointerScale: { [weak self] in self?.scale ?? 1 })
        if !ScreenshotRenderer.isRendering { batteryLabel = PointerBatteryLabel() }
        startUpdateSchedule()
    }

    var selectedPair: PointerPair { library.pair(id: selectedID) ?? PointerPair.featured }

    /// The icon follows what's on screen, falling back to the selection for unknown colors.
    var menuBarPair: PointerPair { appliedPair ?? selectedPair }

    // MARK: Reading the system

    /// `canWrite` is known right after a write that worked. Asking macOS again then ran Apple's `defaults` tool once more, without
    /// Full Disk Access, before the change showed in the app.
    func refreshFromSystem(canWrite: Bool? = nil) {
        let colors = pointer.currentColors()
        appliedPair = library.pair(matching: colors.outline, fill: colors.fill)
        scale = pointer.currentScale()
        needsFullDiskAccess = !(canWrite ?? pointer.canWriteSettings())
        launchAtLogin = settings.launchAtLogin
        syncSelection()
        updateStatus()
    }

    /// The grid highlights the main pair. With per-display colors, what's on screen may be a
    /// display's own pair, so the saved main pair wins there.
    private func syncSelection() {
        if settings.perDisplayColors || settings.perAppColors, let main = settings.lastAppliedPairID, library.pair(id: main) != nil {
            selectedID = main
        } else if let appliedPair {
            selectedID = appliedPair.id
        }
    }

    // MARK: Actions

    func select(_ pair: PointerPair) {
        selectedID = pair.id
        updateStatus()
    }

    func applySelected() {
        apply(selectedPair)
    }

    /// Picking a pair in the menu applies it straight away.
    func choose(_ pair: PointerPair) {
        select(pair)
        applySelected()
        // A display with its own pair keeps it; the choice becomes the pair for every other one.
        automation.applyCurrentDisplayColors()
    }

    /// Puts a pair on screen for the current display only, keeping the main pair as it is.
    func showPair(id: String) {
        guard let pair = library.pair(id: id), pair != appliedPair else { return }
        do {
            try pointer.apply(pair)
            appliedPair = pair
            updateStatus()
        } catch {
            fail(error)
        }
    }

    /// Puts a display's pair and size on screen, skipping whatever is already showing. The size
    /// goes first: macOS shows it instantly, while new colors can take up to half a second to draw.
    func showDisplay(pairID: String?, scale newScale: Double?) {
        if let newScale, abs(newScale - pointer.currentScale()) >= 0.001 { setScale(newScale) }
        if let pairID { showPair(id: pairID) }
    }

    /// Applies a pair by id unless it's already on screen. Used by automation.
    func applyPair(id: String) {
        guard let pair = library.pair(id: id), pair != appliedPair else { return }
        selectedID = pair.id
        apply(pair)
    }

    /// Back to the macOS default pair for the current appearance, at normal size.
    func reset() {
        let systemDefault = PointerPair.systemDefault(dark: automation.isDarkMode)
        do {
            try pointer.apply(systemDefault)
            try pointer.setScale(SystemPointer.minimumScale)
            selectedID = systemDefault.id
            settings.lastAppliedPairID = nil
            settings.lastAppliedScale = nil
            automation.resetAllDisplaySizes()
            refreshFromSystem(canWrite: true)
        } catch {
            fail(error)
        }
    }

    /// Puts back a size a press shrank, so quitting mid-press doesn't leave the pointer small.
    func endPointerPress() {
        pressShrink?.restore()
    }

    /// Changes the size live, as the slider moves.
    func setScale(_ value: Double) {
        scale = value
        highlightOverlay?.refresh()
        do {
            try pointer.setScale(value)
            settings.lastAppliedScale = value
            automation.rememberSizeForCurrentDisplay(value)
        } catch {
            scale = pointer.currentScale()
            fail(error)
        }
    }

    /// A Dock icon makes the app show in the app switcher too. Off, it lives in the menu bar only.
    func applyDockVisibility() {
        NSApp.setActivationPolicy(showsInDock ? .regular : .accessory)
    }

    /// The mouse battery shown next to the menu-bar icon, when it's set to show now.
    var menuBarBattery: Int? {
        batteryDisplay.shows(tracking.batteryLevel, low: lowBattery) ? tracking.batteryLevel : nil
    }

    /// The mouse battery on the Dock icon, when the app is in the Dock and it's set to show now.
    var dockBadgeBattery: Int? {
        showsInDock && dockBattery.shows(tracking.batteryLevel, low: lowBattery) ? tracking.batteryLevel : nil
    }

    /// The level "When low" shows below.
    private var lowBattery: Int { Int(battery.lowLevel) }

    /// The battery as text, with a bolt in front while it's charging.
    func batteryText(_ level: Int) -> String {
        tracking.batteryCharging ? "⚡︎\(level)%" : "\(level)%"
    }

    private func batteryRead(_ level: Int?) {
        showBattery()
        batteryNotifier.check(level: level, charging: tracking.batteryCharging, settings: battery)
        recordBattery()
    }

    /// Redraws the level on the Dock icon and under the pointer from the last reading, as its
    /// settings change, without reading the mice again.
    private func showBattery() {
        updateDockBadge()
        let level = tracking.batteryLevel
        batteryLabel?.show(pointerBattery.shows(level, low: lowBattery) ? level : nil, charging: tracking.batteryCharging,
                           redLevel: battery.redLevel, position: battery.labelPosition)
    }

    private func recordBattery() {
        guard tracksBatteryHistory, !tracking.batteryReadings.isEmpty, !ScreenshotRenderer.isRendering else { return }
        batteryHistory.record(tracking.batteryReadings, at: .now, state: Self.usageState())
        // Most checks, one a minute, only add to the latest reading.
        let shape = batteryHistory.shape
        if shape == savedHistoryShape, settings.saveLatestReadings(of: batteryHistory) { return }
        settings.batteryHistory = batteryHistory
        savedHistoryShape = shape
    }

    /// Leaves the history in one file, as the app quits.
    func finishBatteryHistory() {
        guard !ScreenshotRenderer.isRendering else { return }
        settings.mergeBatteryHistory()
    }

    /// In use when the pointer moved, a button was pressed or it scrolled within the last check.
    private static func usageState() -> UsageState {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .leftMouseDragged]
        let quiet = types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
        return quiet < BatteryReading.checkInterval ? .inUse : .idle
    }

    func clearBatteryHistory() {
        batteryHistory = BatteryHistory()
        settings.batteryHistory = batteryHistory
        savedHistoryShape = batteryHistory.shape
    }

    private func updateDockBadge() {
        NSApp?.dockTile.badgeLabel = dockBadgeBattery.map(batteryText)
    }

    /// Nil when this macOS doesn't expose the setting.
    var shakeToFind: Bool? { pointer.shakeToFindEnabled }

    func setShakeToFind(_ enabled: Bool) {
        do {
            try pointer.setShakeToFind(enabled)
        } catch {
            fail(error)
        }
    }

    /// Back to the macOS default size, leaving the colors alone.
    func resetScale() {
        setScale(SystemPointer.minimumScale)
    }

    var isDefaultScale: Bool { abs(scale - SystemPointer.minimumScale) < 0.01 }

    func copyHex(outline: Bool) {
        let hex = outline ? selectedPair.outline.hex : selectedPair.fill.hex
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        status = .copied("\(outline ? String(localized: "Outline") : String(localized: "Fill")) \(hex)")
    }

    func openFullDiskAccessSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
        NSWorkspace.shared.open(url)
    }

    // MARK: Library

    func addCustom(name: String, outline: RGBA, fill: RGBA) {
        let pair = PointerPair.custom(name: name.isEmpty ? String(localized: "Custom") : name, outline: outline, fill: fill)
        library.add(pair)
        select(pair)
    }

    /// Adds a pair from a website link, reusing an existing pair with the same colors.
    func add(_ link: PairLink, apply shouldApply: Bool) {
        if let existing = library.pair(matching: link.outline, fill: link.fill) {
            select(existing)
        } else {
            addCustom(name: link.name, outline: link.outline, fill: link.fill)
        }
        if shouldApply { applySelected() }
    }

    func updateCustom(_ pair: PointerPair) {
        library.update(pair)
        updateStatus()
    }

    func removeCustom(_ pair: PointerPair) {
        library.remove(id: pair.id)
        if selectedID == pair.id { selectedID = PointerPair.featured.id }
        updateStatus()
    }

    func setHidden(_ hidden: Bool, pair: PointerPair) {
        library.setHidden(hidden, id: pair.id)
    }

    /// KeyPath-friendly visibility binding for a pair row in Preferences › Pairs.
    subscript(showsPair pair: PointerPair) -> Bool {
        get { !library.hiddenIDs.contains(pair.id) }
        set { setHidden(!newValue, pair: pair) }
    }

    func importCustom(from data: Data) throws {
        try library.importCustom(from: data)
    }

    func exportCustom() throws -> Data {
        try library.exportCustom()
    }

    // MARK: Settings

    func exportAllSettings() throws -> Data {
        try SettingsBackup().export(launchAtLogin: settings.launchAtLogin)
    }

    /// Restores every preference from a backup, then relaunches so each part reads it fresh.
    func importAllSettings(from data: Data) throws {
        if let launchAtLogin = try SettingsBackup().restore(from: data) { setLaunchAtLogin(launchAtLogin) }
        try AppUpdater.relaunch()
        NSApp.terminate(nil)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try settings.setLaunchAtLogin(enabled)
        } catch {
            status = .failed(String(localized: "Couldn't change Launch at login: \(error.localizedDescription)"))
        }
        launchAtLogin = settings.launchAtLogin
    }

    // MARK: Private

    private func apply(_ pair: PointerPair) {
        do {
            try pointer.apply(pair)
            settings.lastAppliedPairID = pair.id
            if settings.playSoundOnApply { playApplySound() }
            refreshFromSystem(canWrite: true)
        } catch {
            fail(error)
        }
    }

    /// `NSSound(named:)` hands back one shared sound, and `play()` does nothing while it's still
    /// playing, so a quick second change was silent. Stopping it first restarts it every time.
    private func playApplySound() {
        playSound(named: settings.applySound)
    }

    /// Plays one of the apply sounds now, as when one is picked in Preferences.
    func playSound(named name: String) {
        guard let sound = NSSound(named: ApplySound.resolved(name)) else { return }
        sound.stop()
        sound.play()
    }

    private func reapplyIfNeeded() {
        guard settings.reapplyAtLaunch else { return }
        if let scale = settings.lastAppliedScale, abs(scale - self.scale) > 0.01 { setScale(scale) }
        guard let pair = library.pair(id: settings.lastAppliedPairID), pair != appliedPair else { return }
        apply(pair)
    }

    private func fail(_ error: Error) {
        if error as? SystemPointerError == .permissionDenied { needsFullDiskAccess = true }
        status = .failed(error.localizedDescription)
    }

    private func updateStatus() {
        status = appliedPair?.id == selectedID ? .applied : .notApplied
        highlightOverlay?.refresh()
    }
}

extension AppModel {
    /// KeyPath binding projection for the pointer scale slider.
    var editableScale: Double {
        get { scale }
        set { setScale(newValue) }
    }

    /// KeyPath binding projection for the Launch at login toggle.
    var editableLaunchAtLogin: Bool {
        get { launchAtLogin }
        set { setLaunchAtLogin(newValue) }
    }

    /// Follows macOS light/dark changes so the System theme updates live.
    func observeSystemAppearance() {
        let name = Notification.Name("AppleInterfaceThemeChangedNotification")
        DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            // The new style is written just after the notification.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { self?.systemIsDark = AppTheme.systemIsDark }
            }
        }
    }
}
