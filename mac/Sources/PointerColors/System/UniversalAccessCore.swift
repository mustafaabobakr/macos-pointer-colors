import Foundation

/// Runtime bindings to Apple's private UniversalAccessCore framework.
/// Every symbol is optional: if Apple removes one, the matching feature reports itself unavailable
/// instead of crashing.
final class UniversalAccessCore {
    static let shared = UniversalAccessCore()

    private typealias GetScale = @convention(c) () -> Double
    private typealias SetScale = @convention(c) (Double) -> Void
    private typealias GetBool = @convention(c) () -> Bool
    private typealias SetBool = @convention(c) (Bool) -> Void
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias ReadShownScale = @convention(c) (Int32, UnsafeMutablePointer<Float>) -> Int32
    private typealias ShowScale = @convention(c) (Int32, Float) -> Int32

    private static let libraryPath = "/System/Library/PrivateFrameworks/UniversalAccess.framework/Versions/A/Frameworks/UniversalAccessCore.framework/Versions/A/UniversalAccessCore"
    private static let fallbackNotification = "UniversalAccessDomainMouseSettingsDidChangeNotification"

    private let getScale: GetScale?
    private let setScale: SetScale?
    private let getShakeToFind: GetBool?
    private let setShakeToFind: SetBool?
    private let mainConnection: MainConnection?
    private let readShownScale: ReadShownScale?
    private let showScale: ShowScale?
    private let mouseSettingsNotification: CFString

    private init() {
        let handle = dlopen(Self.libraryPath, RTLD_NOW)
        let graphics = dlopen(nil, RTLD_NOW)
        mainConnection = Self.symbol(graphics, "CGSMainConnectionID").map { unsafeBitCast($0, to: MainConnection.self) }
        readShownScale = Self.symbol(graphics, "CGSGetCursorScale").map { unsafeBitCast($0, to: ReadShownScale.self) }
        showScale = Self.symbol(graphics, "CGSSetCursorScale").map { unsafeBitCast($0, to: ShowScale.self) }
        getScale = Self.symbol(handle, "UACursorGetScale").map { unsafeBitCast($0, to: GetScale.self) }
        setScale = Self.symbol(handle, "UACursorSetScale").map { unsafeBitCast($0, to: SetScale.self) }
        getShakeToFind = Self.symbol(handle, "UAFindMyCursorIsEnabled").map { unsafeBitCast($0, to: GetBool.self) }
        setShakeToFind = Self.symbol(handle, "UAFindMyCursorSetEnabled").map { unsafeBitCast($0, to: SetBool.self) }
        mouseSettingsNotification = Self.notificationName(handle)
    }

    func cursorScale() -> Double? { getScale?() }

    /// "Shake mouse pointer to locate". Nil when the private getter is unavailable.
    func shakeToFindEnabled() -> Bool? { getShakeToFind?() }

    func setShakeToFind(_ enabled: Bool) -> Bool {
        guard let setShakeToFind else { return false }
        setShakeToFind(enabled)
        return true
    }

    /// Returns false when the private setter is unavailable.
    func setCursorScale(_ scale: Double) -> Bool {
        guard let setScale else { return false }
        setScale(scale)
        return true
    }

    /// Reads the live WindowServer cursor scale, including values above UniversalAccess's 4× cap.
    func shownCursorScale() -> Double? {
        guard let mainConnection, let readShownScale else { return nil }
        var scale: Float = 0
        guard readShownScale(mainConnection(), &scale) == 0, scale > 0 else { return nil }
        return Double(scale)
    }

    /// Redraws the pointer at `scale` and nothing else. `UACursorSetScale` also saves the size and
    /// tells every app the mouse settings changed, which, once a frame, cuts off drags in progress.
    /// Returns false when the private WindowServer call is unavailable.
    func showCursorScale(_ scale: Double) -> Bool {
        guard let mainConnection, let showScale else { return false }
        return showScale(mainConnection(), Float(scale)) == 0
    }

    func postMouseSettingsChanged() {
        let name = CFNotificationName(mouseSettingsNotification)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDistributedCenter(), name, nil, nil, true)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), name, nil, nil, true)
    }

    private static func symbol(_ handle: UnsafeMutableRawPointer?, _ name: String) -> UnsafeMutableRawPointer? {
        guard let handle else { return nil }
        return dlsym(handle, name)
    }

    private static func notificationName(_ handle: UnsafeMutableRawPointer?) -> CFString {
        guard let pointer = symbol(handle, "UADomainMouseSettingsDidChangeNotification") else {
            return fallbackNotification as CFString
        }
        return pointer.assumingMemoryBound(to: CFString.self).pointee
    }
}
