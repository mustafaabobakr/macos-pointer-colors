import SwiftUI

/// Preferences › Speed: mouse acceleration and speed, beyond what System Settings offers.
struct TrackingPreferences: View {
    @Bindable var tracking: PointerTracking
    @State private var showsSpeedNote = false

    var body: some View {
        SettingsPage("Speed") {
            SettingsCard("Mouse", anchor: "speed.mouse") {
                SettingsToggle("Disable pointer acceleration", symbol: "equal.circle",
                               caption: "The pointer moves the same distance however fast you move the mouse.",
                               isOn: $tracking.accelerationOff.revealing())
                    .resettable($tracking.accelerationOff, to: false)
                    .featureSpot("clip-acceleration-off")
                NumberSlider(title: tracking.accelerationOff ? "Tracking speed" : "Pointer acceleration",
                             symbol: "gauge.with.dots.needle.67percent",
                             range: MouseTracking.accelerationRange, fractionDigits: 1,
                             value: $tracking.acceleration, defaultValue: tracking.defaultAcceleration,
                             reset: tracking.resetAcceleration, spot: "clip-acceleration")
                Reveal(isShown: !tracking.accelerationOff) {
                    NumberSlider(title: "Pointer speed", symbol: "hare", range: MouseTracking.speedRange, fractionDigits: 3,
                                 value: $tracking.speed, defaultValue: MouseTracking.defaultSpeed,
                                 reset: tracking.resetSpeed, spot: "clip-speed") {
                        if !tracking.miceIgnoringSpeed.isEmpty { speedWarning }
                    }
                }
                Text(footer).appFont(.caption).foregroundStyle(.secondary)
            }
            .featureSpot("tracking")
            .disabled(!tracking.isAvailable)
        }
        .onAppear { tracking.readSystem() }
    }

    private var footer: String {
        if !tracking.isAvailable { return String(localized: "This version of macOS doesn't let apps change mouse tracking.") }
        if !tracking.hasMouse { return String(localized: "Connect a mouse to change its tracking. Trackpads keep their own settings.") }
        return String(localized: "Acceleration makes fast movements go further. Applies to every mouse, and again whenever one connects. Trackpads keep their own settings.")
    }

    private var speedWarning: some View {
        Button { showsSpeedNote.toggle() } label: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Speed not supported")
        .popover(isPresented: $showsSpeedNote, arrowEdge: .top) {
            Text("\(tracking.miceIgnoringSpeed.formatted()) kept its own speed. macOS doesn't let apps change the speed of some mice, like Apple's Magic Mouse; acceleration still works.")
                .fixedSize(horizontal: false, vertical: true)
                .padding()
                .frame(width: 280, alignment: .leading)
        }
    }
}

/// A slider with its range under the title, a field to type an exact value, and a button back to the default.
private struct NumberSlider<Accessory: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    let range: ClosedRange<Double>
    let fractionDigits: Int
    @Binding var value: Double
    let defaultValue: Double
    let reset: () -> Void
    var spot: String?
    @ViewBuilder var accessory: () -> Accessory
    @State private var fieldValue: Double

    init(title: LocalizedStringKey, symbol: String, range: ClosedRange<Double>, fractionDigits: Int, value: Binding<Double>,
         defaultValue: Double, reset: @escaping () -> Void, spot: String? = nil,
         @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }) {
        self.title = title
        self.symbol = symbol
        self.range = range
        self.fractionDigits = fractionDigits
        _value = value
        self.defaultValue = defaultValue
        self.reset = reset
        self.spot = spot
        self.accessory = accessory
        _fieldValue = State(initialValue: value.wrappedValue)
    }

    var body: some View {
        SettingsRow(symbol: symbol, title: Text(title),
                    caption: Text(verbatim: "(\(range.lowerBound.formatted())–\(range.upperBound.formatted()))")) {
            HStack {
                accessory()
                StepSlider(value: $value, range: range, nudge: pow(10, -Double(fractionDigits)), icons: .speed,
                           title: Text(title), spot: spot)
                TextField("", value: $fieldValue,
                          format: .number.precision(.fractionLength(0...fractionDigits)))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .onChange(of: fieldValue) { _, next in
                        let clamped = next.clamped(to: range)
                        if clamped != fieldValue { fieldValue = clamped }
                        if clamped != value { value = clamped }
                    }
                    .onChange(of: value) { _, next in
                        if next != fieldValue { fieldValue = next }
                    }
                Button(action: reset) { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.borderless)
                    .help(String(localized: "Reset to the default, \(defaultValue.formatted(.number.precision(.fractionLength(0...fractionDigits))))"))
                    .accessibilityLabel("Reset to default")
                    .disabled(abs(value - defaultValue) < 0.0005)
            }
            .frame(width: SettingsLayout.widestControl)
        }
    }
}
