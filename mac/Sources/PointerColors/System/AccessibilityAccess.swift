import ApplicationServices

/// Whether macOS lets the app use Accessibility, which the event taps need. Asked each time, since it can be taken away.
@MainActor
enum AccessibilityAccess {
    static var isAllowed: Bool { check() }

    /// Tests stand in for macOS here.
    static var check: () -> Bool = { AXIsProcessTrusted() }
}
