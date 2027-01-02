// taps <pid>: an app's event hooks as macOS lists them: which make events wait, which only listen, and which are on.
import CoreGraphics
let pid = pid_t(CommandLine.arguments[1])!
var n: UInt32 = 0; var list = [CGEventTapInformation](repeating: CGEventTapInformation(), count: 256); CGGetEventTapList(256, &list, &n)
for t in list.prefix(Int(n)) where t.tappingProcess == pid {
    let types = [(5, "moves"), (6, "drags"), (1, "left down"), (25, "other down"), (22, "scrolls"), (10, "keys"), (29, "gestures")].filter { t.eventsOfInterest & (1 << UInt64($0.0)) != 0 }.map(\.1)
    print(t.options == .defaultTap ? "WAITS " : "listens", t.enabled ? "on " : "off", types.joined(separator: ", "), "median wait \(String(format: "%.0f", t.avgUsecLatency)) us")
}
