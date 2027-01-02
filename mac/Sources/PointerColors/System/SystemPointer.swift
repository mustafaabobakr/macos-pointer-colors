import Foundation
import os

enum SystemPointerError: LocalizedError, Equatable {
    /// macOS refused the write to `com.apple.universalaccess`; the app needs Full Disk Access.
    case permissionDenied
    /// The private UniversalAccess function for live pointer size is missing on this macOS.
    case sizeAPIUnavailable
    /// Another private UniversalAccess function is missing on this macOS.
    case featureUnavailable

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return String(localized: "macOS blocked the change. Give Pointer Colors Full Disk Access, then reopen the app.")
        case .sizeAPIUnavailable:
            return String(localized: "This version of macOS doesn't offer live pointer size changes.")
        case .featureUnavailable:
            return String(localized: "This version of macOS doesn't offer that setting.")
        }
    }
}

/// Reads and changes the system pointer: the same settings as
/// System Settings › Accessibility › Display › Pointer.
///
/// Colors and size live in the `com.apple.universalaccess` preferences domain
/// (`cursorOutline`, `cursorFill`, `mouseDriverCursorSize`).
/// That domain is privacy-protected: a direct write needs Full Disk Access, so when it is refused
/// the app falls back to Apple's `defaults` tool (see DefaultsTool).
/// After writing, the Universal Access "mouse settings changed" notification is posted so the
/// system can pick the new colors up.
///
/// Size goes through `UACursorSetScale` in Apple's private UniversalAccessCore framework, the call
/// System Settings itself makes. It is private API, so it is looked up at runtime and may disappear.
struct SystemPointer {
    static let minimumScale = 1.0
    /// System Settings / UniversalAccess caps `UACursorSetScale` at 4×.
    static let systemMaximumScale = 4.0
    /// WindowServer (`CGSSetCursorScale`) accepts up to 10× before clamping.
    static let maximumScale = 10.0

    private static let domain = "com.apple.universalaccess" as CFString
    private static let outlineKey = "cursorOutline" as CFString
    private static let fillKey = "cursorFill" as CFString
    private static let scaleKey = "mouseDriverCursorSize" as CFString

    private let universalAccess = UniversalAccessCore.shared
    /// While rendering feature screenshots the app shows demo settings and must never change the
    /// real pointer, so every write is skipped. What it would have set is kept in `rendered`
    /// instead, so a clip shows the pair that was just picked.
    private let isReadOnly = ScreenshotRenderer.isRendering
    nonisolated(unsafe) private static var rendered: (outline: RGBA, fill: RGBA, scale: Double?)?
    /// Sizes the watcher's queue reads while the main thread changes them, so each goes through one lock.
    private struct LiveSizes {
        /// The size under a press: while a press has the pointer shrunk, it's the size reported and saved.
        var pressedFrom: Double?
        /// Active scale above `systemMaximumScale`, kept live when `universalAccessd` reloads prefs.
        var oversized: Double?
    }

    private static let live = OSAllocatedUnfairLock(initialState: LiveSizes())
    private static var pressedFrom: Double? {
        get { live.withLock { $0.pressedFrom } }
        set { live.withLock { $0.pressedFrom = newValue } }
    }
    private static var oversizedScale: Double? {
        get { live.withLock { $0.oversized } }
        set { live.withLock { $0.oversized = newValue } }
    }
    /// Short-lived watcher on a dedicated queue so main-thread layout never starves it. Touched only on that queue.
    nonisolated(unsafe) private static var oversizedWatcher: DispatchSourceTimer?
    private static let oversizedQueue = DispatchQueue(label: "com.pointercolors.oversized-scale", qos: .userInteractive)

    // MARK: Colors

    func currentColors() -> (outline: RGBA, fill: RGBA) {
        if isReadOnly, let rendered = Self.rendered { return (rendered.outline, rendered.fill) }
        let outline = RGBA(preferenceValue: copy(Self.outlineKey)) ?? PointerPair.macOSLight.outline
        let fill = RGBA(preferenceValue: copy(Self.fillKey)) ?? PointerPair.macOSLight.fill
        return (outline, fill)
    }

    /// Writes both colors directly, or through `defaults` when macOS refuses the direct write.
    func apply(_ pair: PointerPair) throws {
        guard !isReadOnly else { Self.rendered = (pair.outline, pair.fill, Self.rendered?.scale); return }
        let oversized = Self.oversizedScale ?? (currentScale() > Self.systemMaximumScale ? currentScale() : nil)
        if oversized != nil { set(Self.scaleKey, Self.systemMaximumScale as CFNumber) }
        set(Self.outlineKey, pair.outline.preferenceValue as CFDictionary)
        set(Self.fillKey, pair.fill.preferenceValue as CFDictionary)
        if !synchronize() {
            let written = DefaultsTool.write(Self.outlineKey as String, color: pair.outline)
                && DefaultsTool.write(Self.fillKey as String, color: pair.fill)
            guard written else { throw SystemPointerError.permissionDenied }
        }
        universalAccess.postMouseSettingsChanged()
        if let oversized { reapplyOversizedScale(oversized) }
    }

    /// True when pointer settings can be changed, directly or through `defaults`.
    func canWriteSettings() -> Bool {
        guard !isReadOnly else { return true }
        let current = copy(Self.scaleKey)
        set(Self.scaleKey, current)
        if synchronize() { return true }
        return DefaultsTool.write(Self.scaleKey as String, number: currentScale())
    }

    // MARK: Size

    func currentScale() -> Double {
        if let pressedFrom = Self.pressedFrom { return pressedFrom }
        if isReadOnly, let scale = Self.rendered?.scale { return scale }
        if let scale = universalAccess.shownCursorScale() { return scale }
        if let scale = universalAccess.cursorScale() { return scale }
        return (copy(Self.scaleKey) as? NSNumber)?.doubleValue ?? Self.minimumScale
    }

    /// Changes the size live and saves it. Sizes up to 4× go through `UACursorSetScale` and
    /// `com.apple.universalaccess`; sizes above 4× go straight to WindowServer (`CGSSetCursorScale`).
    func setScale(_ scale: Double) throws {
        let value = scale.clamped(to: Self.minimumScale...Self.maximumScale)
        guard !isReadOnly else { return renderScale(value) }
        if value > Self.systemMaximumScale { return try setOversizedScale(value) }
        Self.stopOversizedWatcher()
        Self.oversizedScale = nil
        let previous = currentScale()
        guard universalAccess.setCursorScale(value) else { throw SystemPointerError.sizeAPIUnavailable }
        if Self.pressedFrom != nil { Self.pressedFrom = value }
        set(Self.scaleKey, value as CFNumber)
        if synchronize() || DefaultsTool.write(Self.scaleKey as String, number: value) {
            universalAccess.postMouseSettingsChanged()
            return
        }
        // Undo the in-process change so the app doesn't report a size the system never took.
        _ = universalAccess.setCursorScale(previous)
        set(Self.scaleKey, previous as CFNumber)
        throw SystemPointerError.permissionDenied
    }

    /// Applies a scale above UniversalAccess's 4× ceiling directly through WindowServer,
    /// writes 4× to preferences so `universalAccessd` never flashes back to an older screen's smaller size,
    /// and watches briefly to immediately override any in-flight `universalAccessd` reload.
    private func setOversizedScale(_ value: Double) throws {
        guard universalAccess.showCursorScale(value) else { throw SystemPointerError.sizeAPIUnavailable }
        Self.oversizedScale = value
        if Self.pressedFrom != nil { Self.pressedFrom = value }
        persistCeilingScale()
        reapplyOversizedScale(value)
    }

    private func persistCeilingScale() {
        set(Self.scaleKey, Self.systemMaximumScale as CFNumber)
        if !synchronize() {
            _ = DefaultsTool.write(Self.scaleKey as String, number: Self.systemMaximumScale)
        }
    }

    /// `universalAccessd` reloads `mouseDriverCursorSize` asynchronously after a settings notification
    /// (often twice: at ~215 ms and ~400 ms), clamping WindowServer back to ≤ 4×. Polls every 2 ms on
    /// a dedicated queue for 800 ms so main-thread work never starves it, then stops completely (0% idle CPU).
    private func reapplyOversizedScale(_ target: Double) {
        let access = universalAccess
        // Set here and not on the queue, where it could come after a smaller size had already cleared it.
        Self.oversizedScale = target
        Self.oversizedQueue.async {
            Self.oversizedWatcher?.cancel()
            let deadline = ProcessInfo.processInfo.systemUptime + 0.8
            let timer = DispatchSource.makeTimerSource(queue: Self.oversizedQueue)
            timer.schedule(deadline: .now() + .milliseconds(2), repeating: .milliseconds(2), leeway: .nanoseconds(0))
            timer.setEventHandler {
                guard Self.oversizedScale == target, ProcessInfo.processInfo.systemUptime <= deadline else {
                    Self.oversizedWatcher?.cancel()
                    Self.oversizedWatcher = nil
                    return
                }
                guard Self.pressedFrom == nil else { return }
                if let shown = access.shownCursorScale(), abs(shown - target) > 0.01 {
                    _ = access.showCursorScale(target)
                }
            }
            Self.oversizedWatcher = timer
            timer.resume()
        }
    }

    private static func stopOversizedWatcher() {
        oversizedScale = nil
        oversizedQueue.async {
            oversizedWatcher?.cancel()
            oversizedWatcher = nil
        }
    }

    /// The size a render would have set, kept with the colors it shows.
    private func renderScale(_ value: Double) {
        let colors = currentColors()
        Self.rendered = (colors.outline, colors.fill, value)
    }

    // MARK: Press

    /// Shows `scale` live for a press, without saving it or announcing it. Until `endPress`, `currentScale` keeps
    /// reporting the size from before the press.
    func showPressed(_ scale: Double) {
        guard !isReadOnly else { return }
        if Self.pressedFrom == nil { Self.pressedFrom = currentScale() }
        _ = universalAccess.showCursorScale(scale)
    }

    /// Puts the size from before the press back on screen.
    func endPress() {
        guard let pressedFrom = Self.pressedFrom else { return }
        Self.pressedFrom = nil
        _ = universalAccess.showCursorScale(pressedFrom)
    }

    // MARK: Shake to find

    var shakeToFindEnabled: Bool? { universalAccess.shakeToFindEnabled() }

    func setShakeToFind(_ enabled: Bool) throws {
        guard !isReadOnly else { return }
        guard universalAccess.setShakeToFind(enabled) else { throw SystemPointerError.featureUnavailable }
        if synchronize() { return }
        // The same switch as a global default: true turns shake-to-find off.
        let written = DefaultsTool.write("CGDisableCursorLocationMagnification", bool: !enabled, domain: "-g")
        guard written else { throw SystemPointerError.permissionDenied }
    }

    // MARK: Preferences

    private func copy(_ key: CFString) -> CFPropertyList? {
        CFPreferencesCopyValue(key, Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    private func set(_ key: CFString, _ value: CFPropertyList?) {
        CFPreferencesSetValue(key, value, Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    private func synchronize() -> Bool {
        CFPreferencesSynchronize(Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}
