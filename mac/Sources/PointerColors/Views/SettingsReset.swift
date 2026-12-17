import SwiftUI

/// A setting's way back to its default, defunctionalized without closures so storing it in
/// `EnvironmentValues` doesn't invalidate readers on every parent body pass.
protocol SettingsResetHandler {
    var isChanged: Bool { get }
    func callAsFunction()
}

struct ValueSettingsReset<Value: Equatable>: SettingsResetHandler {
    let binding: Binding<Value>
    let defaultValue: Value

    var isChanged: Bool { binding.wrappedValue != defaultValue }

    func callAsFunction() {
        binding.wrappedValue = defaultValue
    }
}

private struct SettingsResetKey: EnvironmentKey {
    static let defaultValue: (any SettingsResetHandler)? = nil
}

extension EnvironmentValues {
    /// The reset of the setting the row inside is for.
    var settingsReset: (any SettingsResetHandler)? {
        get { self[SettingsResetKey.self] }
        set { self[SettingsResetKey.self] = newValue }
    }
}

extension View {
    /// Gives the setting row inside a reset button after its label, shown while `value` differs
    /// from `defaultValue`, putting the default back when clicked.
    func resettable<Value: Equatable>(_ value: Binding<Value>, to defaultValue: Value) -> some View {
        environment(\.settingsReset, ValueSettingsReset(binding: value, defaultValue: defaultValue))
    }
}

/// The small reset button after a changed setting's label. Its tooltip names the setting.
struct SettingsResetButton: View {
    let reset: any SettingsResetHandler
    /// The setting's label, for the tooltip and VoiceOver.
    let title: Text
    @Environment(\.appTextScale) private var scale

    var body: some View {
        Button { reset() } label: {
            Image(systemName: "arrow.counterclockwise.circle.fill")
                .font(.system(size: 13 * scale))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(Text("Reset “\(title)” to its default"))
        .accessibilityLabel(Text("Reset “\(title)” to its default"))
        .transition(.opacity.combined(with: .scale(scale: 0.6)))
    }
}

/// An empty set of preferences, for building a settings model as it starts out, to read each
/// setting's default from.
enum FactoryDefaults {
    /// Empty preferences of their own for each model, `name` telling them apart.
    static func make(_ name: String) -> UserDefaults {
        let suite = "PointerColors.factoryDefaults.\(name)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}

// Each settings model as it starts out, to read its settings' defaults from. Only models whose
// setup has no side effects get one (zoom, tracking, buttons, hover focus and the locator start
// monitors or read the system); the others keep their defaults as named constants.
extension PointerHighlight {
    static let factory = PointerHighlight(defaults: FactoryDefaults.make("highlight"))
}

extension BatterySettings {
    static let factory = BatterySettings(defaults: FactoryDefaults.make("battery"))
}

extension AppSettings {
    @MainActor static let factory = AppSettings(defaults: FactoryDefaults.make("app"))
}
