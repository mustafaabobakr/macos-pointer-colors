/// Which back and forward a sideways swipe stops while Scroll to move the zoom slides a zoom.
enum ZoomSwipeBlock: String, CaseIterable, Identifiable {
    /// Buttons' swipe doesn't fire, and a scroll's sideways part stays in the zoom even at the
    /// display's edge, so apps' own swipe between pages can't go back or forward either.
    case both
    /// Only Buttons › Swipe sideways to go back and forward is stopped.
    case buttonsSwipe
    /// Swipes go back and forward as usual.
    case none

    var id: Self { self }

    var title: String {
        switch self {
        case .both: String(localized: "Block both")
        case .buttonsSwipe: String(localized: "Buttons' swipe")
        case .none: String(localized: "Don't block")
        }
    }

    /// Buttons › Swipe sideways to go back and forward waits while zoomed.
    var stopsButtonsSwipe: Bool { self != .none }
    /// The sideways part of a scroll never reaches the app while zoomed.
    var keepsSideways: Bool { self == .both }
}
