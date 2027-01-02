import SwiftUI

/// Rows that show only while another setting allows them. Showing them opens a space that grows
/// from nothing to their full height, pushing what's below down and growing the card with it,
/// while they fade in from the top; hiding them closes it again. Nothing is drawn outside that
/// space, so no row shows past the card's edge on the way. In a `SettingsStack` (every card and
/// page), the gap before it opens and closes with it. Animated when the change is, as by a
/// `revealing()` binding, and a Reveal inside another one moves with it.
///
/// Its rows are made after the page is up, in a quiet moment or when they're first needed, then kept. So a page with much hidden opens
/// without waiting for any of it, and showing them still starts at once.
struct Reveal<Content: View>: View {
    let isShown: Bool
    /// The gap between its own rows, before Text size: 13, as in a card.
    var spacing: CGFloat = 13
    @ViewBuilder var content: Content
    @Environment(\.appTextScale) private var scale
    @Environment(\.settingsFocus) private var focus
    /// Its rows have been made.
    @State private var isMade = false
    /// Its place among what waits for a quiet moment.
    @State private var id = UUID()

    /// Shown, or a search result is about to scroll to a card that may be in it. A feature clip finds its rows before they show.
    private var needsRows: Bool { isShown || isMade || focus != nil || FeatureSpots.isRecording }

    var body: some View {
        RevealLayout(shown: isShown ? 1 : 0) {
            if needsRows {
                // They come with the space that opens, never with a fade of their own.
                SettingsStack(spacing: spacing * scale) { content }.transition(.identity)
            }
        }
        .onChange(of: needsRows, initial: true) {
            if needsRows { isMade = true } else { QuietMoments.shared.add(id) { isMade = true } }
        }
        .onDisappear { QuietMoments.shared.remove(id) }
        .clipped()
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
        .accessibilityHidden(!isShown)
        .disabled(!isShown)
        .layoutValue(key: RevealRow.self, value: true)
    }
}

/// Shows `shown` of its content's height, from the top: 0 for none, 1 for all of it. The share is
/// what animates, and the content's height is asked for on every frame, so when the content itself
/// is growing or shrinking, as with a Reveal inside, the space follows it exactly.
private struct RevealLayout: Layout {
    var shown: CGFloat

    var animatableData: CGFloat {
        get { shown }
        set { shown = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? size.width, height: size.height * max(shown, 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
