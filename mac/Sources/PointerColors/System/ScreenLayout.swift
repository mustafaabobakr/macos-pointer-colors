import AppKit

/// Which displays are connected, where they sit and how big they are.
///
/// `didChangeScreenParametersNotification` also comes for every step of a brightness (HDR headroom) fade: macOS
/// fades the built-in display for 2 seconds when the Dock opens, about 60 notifications a second.
/// Compare layouts to skip those, and redo per-display work only when a display really changed.
struct ScreenLayout: Equatable {
    struct Screen: Equatable {
        let id: CGDirectDisplayID?
        let frame: CGRect
        let scale: CGFloat
    }

    let screens: [Screen]

    @MainActor static var current: ScreenLayout {
        ScreenLayout(screens: NSScreen.screens.map {
            Screen(id: $0.displayID, frame: $0.frame, scale: $0.backingScaleFactor)
        })
    }
}
