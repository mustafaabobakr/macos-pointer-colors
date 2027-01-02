// ax <pid> page <title> | ax <pid> close : picks a page in Preferences' sidebar, or closes the window, through accessibility.
import ApplicationServices
import Foundation
let app = AXUIElementCreateApplication(pid_t(CommandLine.arguments[1])!)
func get(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var r: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &r) == .success ? r : nil }
func kids(_ e: AXUIElement) -> [AXUIElement] { get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func text(_ e: AXUIElement) -> String { [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].compactMap { get(e, $0) as? String }.joined(separator: " ") + kids(e).map(text).joined(separator: " ") }
func find(_ e: AXUIElement, _ ok: (AXUIElement) -> Bool) -> AXUIElement? { if ok(e) { return e }; for k in kids(e) { if let f = find(k, ok) { return f } }; return nil }
guard let window = (get(app, kAXWindowsAttribute) as? [AXUIElement])?.first(where: { (get($0, kAXTitleAttribute) as? String) == "Preferences" }) ?? (get(app, kAXWindowsAttribute) as? [AXUIElement])?.first else { print("no window"); exit(1) }
if CommandLine.arguments[2] == "close" {
    guard let b = get(window, kAXCloseButtonAttribute) else { print("no close button"); exit(1) }
    print("close:", AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString).rawValue)
} else {
    let title = CommandLine.arguments[3]
    guard let row = find(window, { (get($0, kAXRoleAttribute) as? String) == "AXRow" && text($0).contains(title) }) else { print("no row"); exit(1) }
    let result = AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue).rawValue
    Thread.sleep(forTimeInterval: 0.5)
    print("select:", result, "selected now:", (get(row, kAXSelectedAttribute) as? Bool) ?? false)
}
