import AppKit
import SwiftUI
import UserNotifications

/// Owns the model so links opened from the website reach the same state the menu shows.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Tooltips, like the reset buttons' "Reset … to its default", show after a quarter second
        // rather than macOS's second or so. Registered, not saved: a delay set system-wide wins.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 250])
        SingleInstance.quitOtherCopies()
        NotificationAccess.center?.delegate = self
        model.applyDockVisibility()
        MenuBarItem.setVisible(model.menuBarVisibility == .always)
        if let path = ScreenshotRenderer.requestedPath {
            ScreenshotRenderer.render(model: model, to: path)
        } else if let request = FeatureClipRecorder.request {
            FeatureClipRecorder.record(request, model: model)
        }
    }

    /// Opening the app again (from Finder, Spotlight or the Dock) shows Preferences, the only way
    /// in while the menu-bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows else { return true }
        PreferencesWindow.shared.show(model: model)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.endPointerPress()
        model.finishBatteryHistory()
        LaserShotDeliveries.shared.finishNow()
        model.installPendingUpdateAtQuit()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.compactMap(PairLink.init(url:)).forEach(confirm)
    }

    /// Links come from outside, so nothing is applied without the user saying so.
    private func confirm(_ link: PairLink) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Add “\(link.name)” to Pointer Colors?")
        alert.informativeText = String(localized: "Outline \(link.outline.hex), fill \(link.fill.hex).")
        alert.addButton(withTitle: String(localized: "Add and Apply"))
        alert.addButton(withTitle: String(localized: "Add"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn: model.add(link, apply: true)
        case .alertSecondButtonReturn: model.add(link, apply: false)
        default: break
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// macOS hides an app's notifications while it's in front, as it is whenever Preferences is
    /// open, which would swallow the battery test.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
