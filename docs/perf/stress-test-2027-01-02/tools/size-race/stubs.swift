// Stand-ins for the app's types and for macOS, so the race check never touches the real pointer.
import Foundation
enum ScreenshotRenderer { static let isRendering = false }
struct PointerPair { var outline: RGBA, fill: RGBA; static let macOSLight = PointerPair(outline: RGBA(red: 1, green: 1, blue: 1), fill: RGBA(red: 0, green: 0, blue: 0)) }
/// Stands in for macOS: remembers the size, and clamps it to 4 now and then as universalaccessd does.
final class UniversalAccessCore: @unchecked Sendable {
    static let shared = UniversalAccessCore()
    private let lock = NSLock(); private var size = 1.0; private(set) var shows: [Double] = []
    func cursorScale() -> Double? { lock.withLock { min(size, 4) } }
    func shownCursorScale() -> Double? { lock.withLock { size } }
    func setCursorScale(_ s: Double) -> Bool { lock.withLock { size = s }; return true }
    func showCursorScale(_ s: Double) -> Bool { lock.withLock { size = s; shows.append(s) }; return true }
    func postMouseSettingsChanged() {}
    func shakeToFindEnabled() -> Bool? { nil }
    func setShakeToFind(_ e: Bool) -> Bool { false }
}
