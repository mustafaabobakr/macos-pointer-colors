import SwiftUI

/// A slider with an optional symbol at each end. Pressing a symbol moves the value one `nudge`
/// toward that end, and holding it keeps going. Every slider in the app is one of these, alone or
/// inside a `ValueSlider` row.
struct StepSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// Snaps the value to this step while dragging; nil slides freely.
    var step: Double?
    /// How far one press on an end symbol moves the value.
    let nudge: Double
    var icons: SliderIcons?
    /// For VoiceOver: what the slider sets, and its value as the row shows it.
    let title: Text
    var valueText: String?
    /// Marks the slider itself, not its ends, for a clip that drags it.
    var spot: String?

    var body: some View {
        HStack(spacing: 6) {
            if let icons { NudgeButton(end: icons.low) { press(towardHigh: false, icons: icons) } }
            slider
                .accessibilityLabel(title)
                .accessibilityValue(valueText ?? "")
                .featureSpot(spot ?? "")
            if let icons { NudgeButton(end: icons.high) { press(towardHigh: true, icons: icons) } }
        }
    }

    /// Moves the knob toward the pressed end: for a reversed slider that's the other way in value.
    private func press(towardHigh: Bool, icons: SliderIcons) {
        let grows = towardHigh != icons.isReversed
        value = SliderNudge.nudged(value, by: grows ? nudge : -nudge, in: range)
    }

    @ViewBuilder private var slider: some View {
        if icons?.isReversed == true {
            ReversedSlider(value: $value, range: range, step: step)
        } else if let step {
            Slider(value: $value, in: range, step: step)
        } else {
            Slider(value: $value, in: range)
        }
    }
}

/// Mirrors a slider's value across `range` so the largest value sits on the left without a closure `Binding`.
private struct ReversedSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double?
    @State private var mirrored: Double

    init(value: Binding<Double>, range: ClosedRange<Double>, step: Double?) {
        _value = value
        self.range = range
        self.step = step
        _mirrored = State(initialValue: range.upperBound + range.lowerBound - value.wrappedValue)
    }

    var body: some View {
        slider
            .onChange(of: mirrored) { _, next in
                let actual = range.upperBound + range.lowerBound - next
                if actual != value { value = actual }
            }
            .onChange(of: value) { _, next in
                let target = range.upperBound + range.lowerBound - next
                if target != mirrored { mirrored = target }
            }
    }

    @ViewBuilder private var slider: some View {
        if let step {
            Slider(value: $mirrored, in: range, step: step)
        } else {
            Slider(value: $mirrored, in: range)
        }
    }
}
