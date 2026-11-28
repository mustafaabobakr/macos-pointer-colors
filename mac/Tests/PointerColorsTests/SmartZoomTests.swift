import AppKit
import IOSurface
import CoreVideo
import Metal
import XCTest
@testable import PointerColors

final class DoublePressTests: XCTestCase {
    func testTwoQuickPressesAreADoublePress() {
        var presses = DoublePress(window: 0.4)
        XCTAssertFalse(presses.press(at: 0))
        XCTAssertTrue(presses.press(at: 0.3))
    }

    func testSlowPressesAreNot() {
        var presses = DoublePress(window: 0.4)
        XCTAssertFalse(presses.press(at: 0))
        XCTAssertFalse(presses.press(at: 0.5))
        XCTAssertTrue(presses.press(at: 0.8))
    }

    /// A third quick press starts a new double press rather than zooming back out at once.
    func testThirdQuickPressStartsAfresh() {
        var presses = DoublePress(window: 0.4)
        XCTAssertFalse(presses.press(at: 0))
        XCTAssertTrue(presses.press(at: 0.2))
        XCTAssertFalse(presses.press(at: 0.4))
        XCTAssertTrue(presses.press(at: 0.6))
    }
}

final class MagicMouseDoubleTapTests: XCTestCase {
    /// Touches one finger at `time` for `length` seconds. True when lifting it finishes a double tap.
    private func tap(_ taps: inout MagicMouseDoubleTap, at time: TimeInterval, length: TimeInterval = 0.1, fingers: Int = 1) -> Bool {
        _ = taps.frame(fingers: fingers, at: time)
        _ = taps.frame(fingers: fingers, at: time + length / 2)
        return taps.frame(fingers: 0, at: time + length)
    }

    /// The timing the Magic Mouse gave in a real test: 0.1 s taps, about 0.2 s apart.
    func testTwoQuickTapsZoom() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(tap(&taps, at: 80.189, length: 0.12))
        XCTAssertTrue(tap(&taps, at: 80.384, length: 0.135))
    }

    func testRestingFingerIsNotATap() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(tap(&taps, at: 0, length: 1.2))
        XCTAssertFalse(tap(&taps, at: 1.3))
    }

    func testTwoFingersAreNotATap() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(tap(&taps, at: 0, fingers: 2))
        XCTAssertFalse(tap(&taps, at: 0.2, fingers: 2))
    }

    func testSlowTapsDontZoom() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(tap(&taps, at: 0))
        XCTAssertFalse(tap(&taps, at: 1))
    }

    /// Two quick scroll flicks look like taps, but each one scrolls, so they never zoom.
    func testScrollFlicksDontZoom() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        for start in [0.0, 0.25] {
            _ = taps.frame(fingers: 1, at: start)
            taps.interrupt(at: start + 0.04)
            XCTAssertFalse(taps.frame(fingers: 0, at: start + 0.1))
        }
    }

    /// The momentum after a flick ends a tap waiting for its second, so a tap right after doesn't pair with it.
    func testScrollEndsAWaitingTap() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(tap(&taps, at: 0))
        taps.interrupt(at: 0.15)
        XCTAssertFalse(tap(&taps, at: 0.3))
    }

    /// A quick click touches the mouse too, so it mustn't count as a tap.
    func testClickIsNotATap() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        _ = taps.frame(fingers: 1, at: 0)
        taps.interrupt(at: 0.03)
        XCTAssertFalse(taps.frame(fingers: 0, at: 0.1))
        XCTAssertFalse(tap(&taps, at: 0.25))
        XCTAssertTrue(tap(&taps, at: 0.45))
    }

    /// Touches one finger at `time` while the pointer moves `travel` points to the right.
    private func movingTap(_ taps: inout MagicMouseDoubleTap, at time: TimeInterval, length: TimeInterval, travel: CGFloat) -> Bool {
        _ = taps.frame(fingers: 1, at: time, pointer: .zero)
        _ = taps.frame(fingers: 1, at: time + length / 2, pointer: CGPoint(x: travel / 2, y: 0))
        return taps.frame(fingers: 0, at: time + length, pointer: CGPoint(x: travel, y: 0))
    }

    /// From the diagnostics log: a finger brushing the mouse as it was moved (0.21 s with 42.5 pt
    /// of pointer travel, then 0.18 s with 55.8 pt) zoomed in by itself.
    func testBrushingTheMouseWhileMovingItDoesntZoom() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(movingTap(&taps, at: 0, length: 0.21, travel: 42.5))
        XCTAssertFalse(movingTap(&taps, at: 0.25, length: 0.178, travel: 55.8))
    }

    /// Real double taps in the log nudged the pointer up to about 5 points, and still zoom.
    func testATapThatNudgesThePointerStillZooms() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(movingTap(&taps, at: 0, length: 0.12, travel: 4.9))
        XCTAssertTrue(movingTap(&taps, at: 0.25, length: 0.122, travel: 1))
    }

    /// From the diagnostics log: a 0.017 s flicker of contact, then a real tap, zoomed by itself.
    func testAContactFlickerIsNotATap() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(tap(&taps, at: 0, length: 0.017))
        XCTAssertFalse(tap(&taps, at: 0.06, length: 0.135))
        XCTAssertFalse(tap(&taps, at: 0.5, length: 0.062))
        XCTAssertTrue(tap(&taps, at: 0.75, length: 0.1))
    }

    /// From the diagnostics log: the finger settling after the mouse was moved flickered for 0.03 s,
    /// then two still 0.167 s touches 0.06 s later zoomed by themselves.
    func testTwoTapsRightAfterAFlickerDontZoom() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(tap(&taps, at: 0, length: 0.03))
        XCTAssertFalse(tap(&taps, at: 0.09, length: 0.167))
        XCTAssertFalse(tap(&taps, at: 0.315, length: 0.167))
    }

    /// From the diagnostics log: a hand settling on the mouse after moving it touched for 0.181 s,
    /// then 0.197 s, both nearly still, and zoomed by itself.
    func testTwoLongStillTouchesDontZoom() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(movingTap(&taps, at: 0, length: 0.181, travel: 6.5))
        XCTAssertFalse(movingTap(&taps, at: 0.285, length: 0.197, travel: 0.8))
    }

    private func sizedTap(_ taps: inout MagicMouseDoubleTap, at time: TimeInterval, length: TimeInterval, size: Float) -> Bool {
        _ = taps.frame(fingers: 1, at: time, size: size)
        _ = taps.frame(fingers: 1, at: time + length / 2, size: size)
        return taps.frame(fingers: 0, at: time + length, size: 0)
    }

    /// From the diagnostics log: 0.10 s after a two-finger touch, a finger grazed the side of the
    /// mouse twice (contacts 0.12 and 0.25) and zoomed by itself.
    func testLightGrazesDontZoom() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(sizedTap(&taps, at: 0, length: 0.106, size: 0.12))
        XCTAssertFalse(sizedTap(&taps, at: 0.134, length: 0.169, size: 0.25))
    }

    /// The double tap that zoomed back out right after: fingertip contacts of 0.88.
    func testFingertipTapsZoom() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(sizedTap(&taps, at: 0, length: 0.139, size: 0.88))
        XCTAssertTrue(sizedTap(&taps, at: 0.212, length: 0.122, size: 0.88))
    }

    /// With no wait after a flicker, the logged grip change zooms again.
    func testNoWaitAfterAFlickerLetsTheLoggedPairZoom() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        taps.limits.settleAfterFlicker = 0
        XCTAssertFalse(tap(&taps, at: 0, length: 0.03))
        XCTAssertFalse(tap(&taps, at: 0.09, length: 0.167))
        XCTAssertTrue(tap(&taps, at: 0.315, length: 0.167))
    }

    /// The closest real double tap in the log came 0.46 s after a flicker, and still zooms.
    func testADoubleTapWellAfterAFlickerZooms() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(tap(&taps, at: 0, length: 0.045))
        XCTAssertFalse(tap(&taps, at: 0.51, length: 0.12))
        XCTAssertTrue(tap(&taps, at: 0.7, length: 0.12))
    }

    /// Loosened limits let the logged flicker and brush through again.
    func testLoosenedLimitsAcceptWhatTheDefaultsRefuse() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        taps.limits = TapLimits(shortest: 0, longest: 0.25, farthestTravel: 100, settleAfterFlicker: 0, lightest: 0)
        XCTAssertFalse(tap(&taps, at: 0, length: 0.017))
        XCTAssertTrue(movingTap(&taps, at: 0.06, length: 0.178, travel: 55.8))
    }

    /// One moving touch ruins only itself: the next two still taps zoom.
    func testAMovingTouchDoesntPairWithAStillTap() {
        var taps = MagicMouseDoubleTap(window: 0.5)
        XCTAssertFalse(movingTap(&taps, at: 0, length: 0.1, travel: 30))
        XCTAssertFalse(tap(&taps, at: 0.2))
        XCTAssertTrue(tap(&taps, at: 0.4))
    }
}

final class ZoomGeometryTests: XCTestCase {
    /// The spot under the pointer is the spot shown under it.
    func testWholeScreenKeepsThePointersSpot() {
        let pointer = CGPoint(x: 0.3, y: 0.8)
        let rect = ZoomGeometry.wholeScreen(pointer: pointer, amount: 2)
        XCTAssertEqual(rect.width, 0.5, accuracy: 1e-9)
        XCTAssertEqual(rect.minX + pointer.x * rect.width, pointer.x, accuracy: 1e-9)
        XCTAssertEqual(rect.minY + pointer.y * rect.height, pointer.y, accuracy: 1e-9)
    }

    func testLayerRectStartsAtTheBottom() {
        let rect = ZoomGeometry.layerRect(CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.2))
        XCTAssertEqual(rect.minY, 0.7, accuracy: 1e-9)
    }

    /// A lens's edges land on whole pixels, so its picture is never resampled on screen.
    func testPixelAlignedLandsOnWholePixels() {
        let rect = ZoomGeometry.pixelAligned(CGRect(x: 10.3, y: 20.6, width: 300.4, height: 0.2), scale: 2)
        XCTAssertEqual(rect, CGRect(x: 10.5, y: 20.5, width: 300.0, height: 0.5))
        let flat = ZoomGeometry.pixelAligned(CGRect(x: 10.3, y: 20.6, width: 300.4, height: 0.2), scale: 1)
        XCTAssertEqual(flat, CGRect(x: 10, y: 21, width: 301, height: 1))
    }
}

@MainActor
final class MagicMouseZoomSettingsTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let name = "MagicMouseZoomSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testFreshInstallIsOffAt2xWholeScreen() {
        let zoom = MagicMouseZoom(defaults: makeDefaults())
        XCTAssertFalse(zoom.isOn)
        XCTAssertEqual(zoom.style, .wholeScreen)
        XCTAssertEqual(zoom.amount, 2)
        XCTAssertEqual(zoom.lensSize, 300)
        XCTAssertEqual(zoom.tapWindow, MagicMouseZoom.defaultTapWindow)
        XCTAssertEqual(zoom.animationLength, 0.25)
        XCTAssertTrue(zoom.showsInScreenShare)
    }

    func testSettingsAreSaved() {
        let defaults = makeDefaults()
        let zoom = MagicMouseZoom(defaults: defaults)
        zoom.style = .lens
        zoom.amount = 3.5
        zoom.lensSize = 420
        zoom.tapWindow = 0.6
        zoom.showsInScreenShare = false
        let reloaded = MagicMouseZoom(defaults: defaults)
        XCTAssertFalse(reloaded.showsInScreenShare)
        XCTAssertEqual(reloaded.style, .lens)
        XCTAssertEqual(reloaded.amount, 3.5)
        XCTAssertEqual(reloaded.lensSize, 420)
        XCTAssertEqual(reloaded.tapWindow, 0.6)
    }

    /// A backup from elsewhere could hold a value outside the slider.
    func testOutOfRangeValuesAreClamped() {
        let defaults = makeDefaults()
        defaults.set(9.0, forKey: "magicMouseZoomAmount")
        defaults.set(50.0, forKey: "magicMouseZoomLensSize")
        let zoom = MagicMouseZoom(defaults: defaults)
        XCTAssertEqual(zoom.amount, 5)
        XCTAssertEqual(zoom.lensSize, 150)
    }
}

final class ZoomAnimationTests: XCTestCase {
    func testGrowsOverItsLength() {
        var animation = ZoomAnimation(length: 0.2)
        animation.target = 1
        animation.advance(by: 0.1)
        XCTAssertEqual(animation.progress, 0.5, accuracy: 1e-9)
        XCTAssertFalse(animation.isFinished)
        animation.advance(by: 0.2)
        XCTAssertEqual(animation.progress, 1)
        XCTAssertTrue(animation.isFinished)
    }

    func testShrinksBackFromWhereItIs() {
        var animation = ZoomAnimation(length: 0.2)
        animation.target = 1
        animation.advance(by: 0.15)
        animation.target = 0
        animation.advance(by: 0.1)
        XCTAssertEqual(animation.progress, 0.25, accuracy: 1e-9)
    }

    func testNoLengthJumps() {
        var animation = ZoomAnimation(length: 0)
        animation.target = 1
        animation.advance(by: 0)
        XCTAssertTrue(animation.isFinished)
        XCTAssertEqual(animation.eased, 1)
    }

    func testEasingStartsQuicklyAndSettles() {
        var animation = ZoomAnimation(length: 1)
        animation.target = 1
        animation.advance(by: 0.5)
        XCTAssertGreaterThan(animation.eased, 0.5)
    }
}

@MainActor
final class NativeZoomAppsTests: XCTestCase {
    private func makeZoom() -> (MagicMouseZoom, UserDefaults) {
        let name = "NativeZoomAppsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return (MagicMouseZoom(defaults: defaults), defaults)
    }

    func testStartsWithThePickedApps() {
        let (zoom, _) = makeZoom()
        XCTAssertTrue(zoom.leavesNativeZoom)
        XCTAssertEqual(zoom.nativeZoomApps.map(\.bundleID),
                       ["com.apple.Safari", "com.google.Chrome", "com.brave.Browser", "com.apple.Preview", "com.apple.Photos"])
    }

    func testListedAppIsLeftToMacOS() {
        let (zoom, _) = makeZoom()
        XCTAssertTrue(zoom.leavesToMacOS("com.apple.Safari", isZoomed: false))
        XCTAssertFalse(zoom.leavesToMacOS("com.apple.finder", isZoomed: false))
        XCTAssertFalse(zoom.leavesToMacOS(nil, isZoomed: false))
    }

    /// Once Pointer Colors has zoomed in, a double tap over Safari still zooms it back out.
    func testOwnZoomAlwaysZoomsOut() {
        let (zoom, _) = makeZoom()
        XCTAssertFalse(zoom.leavesToMacOS("com.apple.Safari", isZoomed: true))
    }

    func testSwitchOffZoomsEverywhere() {
        let (zoom, _) = makeZoom()
        zoom.leavesNativeZoom = false
        XCTAssertFalse(zoom.leavesToMacOS("com.apple.Safari", isZoomed: false))
    }

    func testRemovedAppStaysRemoved() {
        let (zoom, defaults) = makeZoom()
        zoom.removeNativeZoomApp("com.apple.Photos")
        XCTAssertFalse(MagicMouseZoom(defaults: defaults).nativeZoomApps.contains { $0.bundleID == "com.apple.Photos" })
    }

    func testSwitchedOffAppIsZoomedButStaysListed() {
        let (zoom, defaults) = makeZoom()
        zoom.setNativeZoomApp("com.apple.Safari", isOn: false)
        XCTAssertFalse(zoom.leavesToMacOS("com.apple.Safari", isZoomed: false))
        XCTAssertTrue(zoom.leavesToMacOS("com.google.Chrome", isZoomed: false))
        let reloaded = MagicMouseZoom(defaults: defaults)
        XCTAssertEqual(reloaded.nativeZoomApps.first { $0.bundleID == "com.apple.Safari" }?.isOn, false)
    }

    /// Lists saved before apps had their own switch load with every app on.
    func testOldSavedListLoadsAllOn() throws {
        let old = #"[{"bundleID":"com.apple.Safari","name":"Safari"}]"#
        let apps = try JSONDecoder().decode([ZoomApp].self, from: Data(old.utf8))
        XCTAssertEqual(apps.map(\.isOn), [true])
    }
}

final class StillZoomEdgeTests: XCTestCase {
    private let display = CGRect(x: 3840, y: 0, width: 3456, height: 2234)

    /// Pushed past the right edge, the pointer stops 10 points short of it.
    func testStopsTenPointsFromTheEdge() {
        let kept = ZoomGeometry.kept(CGPoint(x: 7400, y: -50), inside: display, margin: 10)
        XCTAssertEqual(kept, CGPoint(x: 7286, y: 10))
    }

    func testMovesFreelyInside() {
        let point = CGPoint(x: 5000, y: 1000)
        XCTAssertEqual(ZoomGeometry.kept(point, inside: display, margin: 10), point)
    }
}

@MainActor
final class ZoomMotionSettingsTests: XCTestCase {
    func testStaysByDefaultAndIsSaved() {
        let name = "ZoomMotionSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        let zoom = MagicMouseZoom(defaults: defaults)
        XCTAssertEqual(zoom.motion, .stays)
        zoom.motion = .follows
        XCTAssertEqual(MagicMouseZoom(defaults: defaults).motion, .follows)
    }
}

@MainActor
final class LensShapeTests: XCTestCase {
    func testRectangleByDefaultAndSaved() {
        let name = "LensShapeTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        let zoom = MagicMouseZoom(defaults: defaults)
        XCTAssertEqual(zoom.lensShape, .rectangle)
        zoom.lensShape = .circle
        XCTAssertEqual(MagicMouseZoom(defaults: defaults).lensShape, .circle)
    }

    func testCornerRadius() {
        XCTAssertEqual(LensShape.square.cornerRadius(for: CGSize(width: 300, height: 300)), 0)
        XCTAssertEqual(LensShape.circle.cornerRadius(for: CGSize(width: 300, height: 300)), 150)
    }

    /// Rectangle comes first, so it's the first segment.
    func testRectangleIsFirstAnd16By9() {
        XCTAssertEqual(LensShape.allCases.first, .rectangle)
        XCTAssertEqual(LensShape.rectangle.size(width: 640), CGSize(width: 640, height: 360))
        XCTAssertEqual(LensShape.square.size(width: 640), CGSize(width: 640, height: 640))
    }
}

@MainActor
final class LensBorderTests: XCTestCase {
    private func makeZoom() -> (MagicMouseZoom, UserDefaults) {
        let name = "LensBorderTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return (MagicMouseZoom(defaults: defaults), defaults)
    }

    func testWhiteByDefault() {
        let (zoom, _) = makeZoom()
        XCTAssertEqual(zoom.lensBorder, .white)
        XCTAssertEqual(zoom.borderColor, MagicMouseZoom.whiteBorder)
    }

    func testPairFollowsThePair() {
        let (zoom, _) = makeZoom()
        let green = RGBA(red: 0, green: 1, blue: 0)
        zoom.pairColor = { green }
        zoom.lensBorder = .pair
        XCTAssertEqual(zoom.borderColor, green)
    }

    func testCustomColorIsSaved() {
        let (zoom, defaults) = makeZoom()
        let pink = RGBA(red: 1, green: 0.2, blue: 0.6)
        zoom.lensBorder = .custom
        zoom.lensBorderColor = pink
        let reloaded = MagicMouseZoom(defaults: defaults)
        XCTAssertEqual(reloaded.lensBorder, .custom)
        XCTAssertEqual(reloaded.borderColor, pink)
    }
}

/// The ring and laser are left out of the zoom's capture, so they must draw above the zoom window.
@MainActor
final class ZoomWindowLevelTests: XCTestCase {
    func testZoomSitsUnderTheOverlays() {
        XCTAssertLessThan(ScreenZoom.level.rawValue, NSWindow.Level.screenSaver.rawValue)
    }
}

/// The laser's keys or a drawing hold a lens or following zoom still, when the setting allows it.
@MainActor
final class ZoomHoldForLaserTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let name = "ZoomHoldForLaserTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return (defaults, name)
    }

    func testHoldsWhileDrawingByDefault() {
        let zoom = MagicMouseZoom(defaults: makeDefaults().0)
        XCTAssertTrue(zoom.holdsForLaser)
        zoom.laserHolds(true)
        XCTAssertTrue(zoom.isHeldForLaser)
        zoom.laserHolds(false)
        zoom.laserHolds(false)
        XCTAssertFalse(zoom.isHeldForLaser, "repeated ends are fine")
    }

    func testOffNeverHolds() {
        let zoom = MagicMouseZoom(defaults: makeDefaults().0)
        zoom.laserHolds(true)
        zoom.holdsForLaser = false
        XCTAssertFalse(zoom.isHeldForLaser, "turning it off lets go at once")
        zoom.laserHolds(true)
        XCTAssertFalse(zoom.isHeldForLaser)
    }

    func testTapLimitsStartAtTheLoggedDefaults() {
        let zoom = MagicMouseZoom(defaults: makeDefaults().0)
        XCTAssertEqual(zoom.shortestTap, 0.05)
        XCTAssertEqual(zoom.longestTap, 0.17)
        XCTAssertEqual(zoom.tapTravel, 10)
        XCTAssertEqual(zoom.flickerSettle, 0.3)
        XCTAssertEqual(zoom.lightestTap, 0.5)
        XCTAssertTrue(zoom.hasDefaultTapLimits)
    }

    func testTapLimitsAreSavedClampedAndReset() {
        let (defaults, _) = makeDefaults()
        let zoom = MagicMouseZoom(defaults: defaults)
        zoom.shortestTap = 0.03
        zoom.longestTap = 0.3
        zoom.tapTravel = 25
        zoom.flickerSettle = 0.5
        zoom.lightestTap = 0.3
        XCTAssertFalse(zoom.hasDefaultTapLimits)
        let reloaded = MagicMouseZoom(defaults: defaults)
        XCTAssertEqual(reloaded.shortestTap, 0.03)
        XCTAssertEqual(reloaded.longestTap, 0.3)
        XCTAssertEqual(reloaded.tapTravel, 25)
        XCTAssertEqual(reloaded.flickerSettle, 0.5)
        XCTAssertEqual(reloaded.lightestTap, 0.3, accuracy: 0.0001)
        reloaded.restoreTapLimits()
        XCTAssertTrue(MagicMouseZoom(defaults: defaults).hasDefaultTapLimits)
        defaults.set(5.0, forKey: "magicMouseZoomShortestTap")
        defaults.set(-3.0, forKey: "magicMouseZoomTapTravel")
        let clamped = MagicMouseZoom(defaults: defaults)
        XCTAssertEqual(clamped.shortestTap, MagicMouseZoom.shortestTapRange.upperBound)
        XCTAssertEqual(clamped.tapTravel, MagicMouseZoom.tapTravelRange.lowerBound)
    }

    func testDetectionStartsWithMacOSAndIsSaved() throws {
        let (source, sourceName) = makeDefaults()
        let zoom = MagicMouseZoom(defaults: source)
        XCTAssertEqual(zoom.tapDetection, .macOS)
        zoom.tapDetection = .both
        XCTAssertEqual(MagicMouseZoom(defaults: source).tapDetection, .both)
        let data = try SettingsBackup(defaults: source, domain: sourceName).export(launchAtLogin: false)
        let (target, targetName) = makeDefaults()
        try SettingsBackup(defaults: target, domain: targetName).restore(from: data)
        XCTAssertEqual(MagicMouseZoom(defaults: target).tapDetection, .both)
    }

    func testUpscalingStartsSmoothAndIsSaved() throws {
        let (source, sourceName) = makeDefaults()
        let zoom = MagicMouseZoom(defaults: source)
        XCTAssertEqual(zoom.upscaling, .smooth)
        zoom.upscaling = .sharper
        XCTAssertEqual(MagicMouseZoom(defaults: source).upscaling, .sharper)
        let data = try SettingsBackup(defaults: source, domain: sourceName).export(launchAtLogin: false)
        let (target, targetName) = makeDefaults()
        try SettingsBackup(defaults: target, domain: targetName).restore(from: data)
        XCTAssertEqual(MagicMouseZoom(defaults: target).upscaling, .sharper)
    }

    func testMetalFXIsSavedAndBackedUp() throws {
        let (source, sourceName) = makeDefaults()
        let zoom = MagicMouseZoom(defaults: source)
        zoom.upscaling = .metalFX
        XCTAssertEqual(MagicMouseZoom(defaults: source).upscaling, .metalFX)
        let data = try SettingsBackup(defaults: source, domain: sourceName).export(launchAtLogin: false)
        let (target, targetName) = makeDefaults()
        try SettingsBackup(defaults: target, domain: targetName).restore(from: data)
        XCTAssertEqual(MagicMouseZoom(defaults: target).upscaling, .metalFX)
        XCTAssertEqual(ZoomUpscaling.metalFX.enlargement, .metalFX)
    }

    /// MetalFX's part is rounded to whole pixels, kept at least one pixel and inside the picture.
    func testPixelRectRoundsAndStaysInside() {
        XCTAssertEqual(PixelRect(CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25), width: 100, height: 40),
                       PixelRect(x: 25, y: 20, width: 50, height: 10))
        XCTAssertEqual(PixelRect(CGRect(x: 0.104, y: 0, width: 0.5, height: 1), width: 100, height: 40).x, 10)
        XCTAssertEqual(PixelRect(CGRect(x: 0.9, y: 0.9, width: 0.3, height: 0.3), width: 100, height: 40),
                       PixelRect(x: 70, y: 28, width: 30, height: 12))
        XCTAssertEqual(PixelRect(CGRect(x: 0.5, y: 0.5, width: 0.001, height: 0.001), width: 100, height: 40).width, 1)
    }

    func testMacOSDetectionNeedsTheEventTap() {
        let zoom = MagicMouseZoom(defaults: makeDefaults().0)
        zoom.style = .lens
        zoom.isOn = true
        XCTAssertTrue(zoom.needsAccessibility)
        zoom.tapDetection = .pointerColors
        XCTAssertFalse(zoom.needsAccessibility)
        zoom.isOn = false
    }

    func testBackupCarriesTheTapLimits() throws {
        let (source, sourceName) = makeDefaults()
        let zoom = MagicMouseZoom(defaults: source)
        zoom.shortestTap = 0.02
        zoom.longestTap = 0.4
        zoom.tapTravel = 40
        zoom.flickerSettle = 0.6
        zoom.lightestTap = 0.8
        let data = try SettingsBackup(defaults: source, domain: sourceName).export(launchAtLogin: false)
        let (target, targetName) = makeDefaults()
        try SettingsBackup(defaults: target, domain: targetName).restore(from: data)
        let restored = MagicMouseZoom(defaults: target)
        XCTAssertEqual(restored.shortestTap, 0.02)
        XCTAssertEqual(restored.longestTap, 0.4)
        XCTAssertEqual(restored.tapTravel, 40)
        XCTAssertEqual(restored.flickerSettle, 0.6)
        XCTAssertEqual(restored.lightestTap, 0.8, accuracy: 0.0001)
    }

    func testBackupCarriesTheSetting() throws {
        let (source, sourceName) = makeDefaults()
        MagicMouseZoom(defaults: source).holdsForLaser = false
        let data = try SettingsBackup(defaults: source, domain: sourceName).export(launchAtLogin: false)
        let (target, targetName) = makeDefaults()
        try SettingsBackup(defaults: target, domain: targetName).restore(from: data)
        XCTAssertFalse(MagicMouseZoom(defaults: target).holdsForLaser)
    }
}

final class TapVotesTests: XCTestCase {
    func testMacOSOnlyZoomsOnMacOSAlone() {
        var votes = TapVotes(detection: .macOS)
        XCTAssertFalse(votes.own(at: 1))
        XCTAssertTrue(votes.macOS(at: 1))
    }

    func testPointerColorsOnlyIgnoresMacOS() {
        var votes = TapVotes(detection: .pointerColors)
        XCTAssertFalse(votes.macOS(at: 1))
        XCTAssertTrue(votes.own(at: 1))
    }

    /// From the probe: macOS's double tap came 11 ms before Pointer Colors' own.
    func testBothZoomsWhenTheyAgreeInEitherOrder() {
        var votes = TapVotes(detection: .both)
        XCTAssertFalse(votes.macOS(at: 28412.702))
        XCTAssertTrue(votes.own(at: 28412.713))
        XCTAssertFalse(votes.own(at: 30))
        XCTAssertTrue(votes.macOS(at: 30.05))
    }

    func testBothNeedsTheTwoCloseTogether() {
        var votes = TapVotes(detection: .both)
        XCTAssertFalse(votes.macOS(at: 1))
        XCTAssertFalse(votes.own(at: 1.5))
    }

    /// One agreement makes one zoom; a stray vote right after doesn't pair with it again.
    func testAnAgreementIsUsedUp() {
        var votes = TapVotes(detection: .both)
        XCTAssertFalse(votes.macOS(at: 1))
        XCTAssertTrue(votes.own(at: 1.01))
        XCTAssertFalse(votes.macOS(at: 1.05))
    }

    func testTheGestureEventTypeExists() {
        XCTAssertEqual(MagicMouseZoom.gestureEvent.rawValue, 29)
    }
}

@MainActor
final class ZoomSharpenerTests: XCTestCase {
    /// A capture whose top half is `top` and bottom half `bottom` (BGRA bytes).
    private func capture(width: Int = 64, height: Int = 64, top: [UInt8] = [255, 255, 255, 255],
                         bottom: [UInt8] = [0, 0, 0, 255]) -> IOSurfaceRef {
        let surface = IOSurfaceCreate([kIOSurfaceWidth: width, kIOSurfaceHeight: height, kIOSurfaceBytesPerElement: 4,
                                       kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA] as CFDictionary)!
        IOSurfaceLock(surface, [], nil)
        let base = IOSurfaceGetBaseAddress(surface).assumingMemoryBound(to: UInt8.self)
        let row = IOSurfaceGetBytesPerRow(surface)
        for y in 0..<height {
            for x in 0..<width { (0..<4).forEach { base[y * row + x * 4 + $0] = (y < height / 2 ? top : bottom)[$0] } }
        }
        IOSurfaceUnlock(surface, [], nil)
        return surface
    }

    private func texture(_ surface: IOSurfaceRef, _ device: MTLDevice) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: IOSurfaceGetWidth(surface),
                                                                  height: IOSurfaceGetHeight(surface), mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0))
    }

    /// `part` of `source` enlarged by the zoom's `enlargement` into a new `width` × `height` surface.
    private func enlarged(_ source: IOSurfaceRef, part: CGRect, width: Int, height: Int,
                          enlargement: ZoomEnlargement = .lanczos(sharpening: 1)) throws -> IOSurfaceRef {
        let enlarger = try XCTUnwrap(SharpEnlarger.shared)
        let target = capture(width: width, height: height)
        let buffer = try XCTUnwrap(enlarger.queue.makeCommandBuffer())
        enlarger.encode(try texture(source, enlarger.device), part: part, enlargement: enlargement,
                        into: try texture(target, enlarger.device), on: buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
        return target
    }

    private func pixel(_ surface: IOSurfaceRef, x: Int, y: Int) -> [UInt8] {
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let base = IOSurfaceGetBaseAddress(surface).assumingMemoryBound(to: UInt8.self)
        let offset = y * IOSurfaceGetBytesPerRow(surface) + x * 4
        return Array(UnsafeBufferPointer(start: base + offset, count: 4))
    }

    /// The part is counted from the top left, as the zoom counts it: the top quarter is white.
    func testKeepsTheTopAtTheTop() throws {
        let top = try enlarged(capture(), part: CGRect(x: 0.25, y: 0, width: 0.5, height: 0.25), width: 64, height: 32)
        XCTAssertGreaterThan(pixel(top, x: 32, y: 16)[0], 200)
        let bottom = try enlarged(capture(), part: CGRect(x: 0.25, y: 0.75, width: 0.5, height: 0.25), width: 64, height: 32)
        XCTAssertLessThan(pixel(bottom, x: 32, y: 16)[0], 50)
    }

    /// A flat color comes out exactly as it went in, edges included: no color management, and the
    /// capture's edge repeats past it rather than black seeping in.
    func testColorsPassThroughExactly() throws {
        let color: [UInt8] = [220, 160, 30, 255]
        let out = try enlarged(capture(top: color, bottom: color), part: CGRect(x: 0, y: 0, width: 0.4, height: 0.4), width: 160, height: 160)
        for (x, y) in [(0, 0), (80, 80), (159, 0), (0, 159)] { XCTAssertEqual(pixel(out, x: x, y: y), color, "at \(x), \(y)") }
    }

    /// MetalFX keeps the top at the top too, from the part rounded to whole pixels.
    func testMetalFXKeepsTheTopAtTheTop() throws {
        try XCTSkipUnless(try XCTUnwrap(SharpEnlarger.shared).runsMetalFX, "This graphics chip doesn't run MetalFX.")
        let top = try enlarged(capture(), part: CGRect(x: 0.25, y: 0, width: 0.5, height: 0.25), width: 64, height: 32,
                               enlargement: .metalFX)
        XCTAssertGreaterThan(pixel(top, x: 32, y: 16)[0], 200)
        let bottom = try enlarged(capture(), part: CGRect(x: 0.25, y: 0.75, width: 0.5, height: 0.25), width: 64, height: 32,
                                  enlargement: .metalFX)
        XCTAssertLessThan(pixel(bottom, x: 32, y: 16)[0], 50)
    }

    /// A flat color comes out of MetalFX as it went in, at the edges too.
    func testMetalFXPassesFlatColorsThrough() throws {
        try XCTSkipUnless(try XCTUnwrap(SharpEnlarger.shared).runsMetalFX, "This graphics chip doesn't run MetalFX.")
        let color: [UInt8] = [220, 160, 30, 255]
        let out = try enlarged(capture(top: color, bottom: color), part: CGRect(x: 0, y: 0, width: 0.4, height: 0.4),
                               width: 160, height: 160, enlargement: .metalFX)
        for (x, y) in [(0, 0), (80, 80), (159, 0), (0, 159)] {
            let got = pixel(out, x: x, y: y)
            for channel in 0..<3 { XCTAssertEqual(Int(got[channel]), Int(color[channel]), accuracy: 1, "at \(x), \(y)") }
        }
    }

    /// The layer has no color profile, so the window server shows its pixels as they are, in the
    /// display's own colors; it stays hidden until it shows a picture.
    func testTheLayerShowsDisplayColorsOnceDrawn() throws {
        let sharpener = try XCTUnwrap(ZoomSharpener())
        XCTAssertNil(sharpener.layer.colorspace)
        XCTAssertTrue(sharpener.layer.isHidden)
        sharpener.show(HeldFrame(capture()), number: 1, part: CGRect(x: 0, y: 0, width: 1, height: 1),
                       size: CGSize(width: 200, height: 100), enlargement: .lanczos(sharpening: 1))
        XCTAssertTrue(sharpener.isShowing)
        XCTAssertFalse(sharpener.layer.isHidden)
        XCTAssertEqual(sharpener.layer.drawableSize, CGSize(width: 200, height: 100))
        sharpener.reset()
        XCTAssertFalse(sharpener.isShowing)
        XCTAssertTrue(sharpener.layer.isHidden)
    }

    /// The same picture twice is drawn once; a new frame, or another way of enlarging, draws another.
    func testTheSameJobIsntDrawnAgain() throws {
        let sharpener = try XCTUnwrap(ZoomSharpener())
        let frame = HeldFrame(capture())
        let part = CGRect(x: 0, y: 0, width: 1, height: 1), size = CGSize(width: 64, height: 64)
        let sharp = ZoomEnlargement.lanczos(sharpening: 0.5)
        sharpener.show(frame, number: 1, part: part, size: size, enlargement: sharp)
        sharpener.show(frame, number: 1, part: part, size: size, enlargement: sharp)
        sharpener.show(frame, number: 2, part: part, size: size, enlargement: sharp)
        XCTAssertEqual(sharpener.picturesDrawn, 2)
        guard sharpener.canDraw(.metalFX) else { return }
        sharpener.show(frame, number: 2, part: part, size: size, enlargement: .metalFX)
        XCTAssertEqual(sharpener.picturesDrawn, 3)
    }
}

@MainActor
final class ZoomUpscalingSampleTests: XCTestCase {
    /// Each card's sample fills its frame in the display's pixels, and the choices look different.
    /// Each card's sample fills its frame in the display's pixels, and the choices look different.
    func testSamplesFillTheirFrameAndDiffer() throws {
        let size = CGSize(width: 160, height: 64)
        let pictures = try ZoomUpscaling.allCases.map {
            try XCTUnwrap(ZoomUpscalingSample.picture($0, size: size, amount: 2.5, scale: 2, dark: false))
        }
        for picture in pictures {
            XCTAssertEqual(picture.width, 320)
            XCTAssertEqual(picture.height, 128)
        }
        let bytes = pictures.map { $0.dataProvider?.data as Data? }
        XCTAssertEqual(bytes.count, 4)
        for i in bytes.indices { for j in bytes.indices where j > i { XCTAssertNotEqual(bytes[i], bytes[j], "cards \(i) and \(j)") } }
    }

    func testEveryChoiceSaysWhatItCosts() {
        for option in ZoomUpscaling.allCases {
            XCTAssertFalse(option.upsides.isEmpty)
            XCTAssertFalse(option.downsides.isEmpty)
        }
    }
}


final class HeldFrameTests: XCTestCase {
    /// The capture paints new frames into surfaces not in use, so a held one must count as in use.
    func testAHeldFrameIsInUseUntilLetGo() throws {
        let surface = try XCTUnwrap(IOSurfaceCreate([
            kIOSurfaceWidth: 8, kIOSurfaceHeight: 8, kIOSurfaceBytesPerElement: 4,
            kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA,
        ] as CFDictionary))
        XCTAssertFalse(IOSurfaceIsInUse(surface))
        var frame: HeldFrame? = HeldFrame(surface)
        XCTAssertTrue(IOSurfaceIsInUse(surface))
        XCTAssertEqual(frame?.surface, surface)
        frame = nil
        XCTAssertFalse(IOSurfaceIsInUse(surface))
    }
}

/// Scroll to move the zoom: a Magic Mouse or trackpad scroll slides a zoom that stays put.
@MainActor
final class ZoomScrollTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let name = "ZoomScrollTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return (defaults, name)
    }

    /// The view slides inside the display, and what the edges stop comes back.
    func testSlidStaysOnTheDisplay() {
        let rect = CGRect(x: 0.2, y: 0.4, width: 0.5, height: 0.5)
        let free = ZoomGeometry.slid(rect, by: CGVector(dx: 0.1, dy: -0.3))
        XCTAssertEqual(free.rect.minX, 0.3, accuracy: 1e-9)
        XCTAssertEqual(free.rect.minY, 0.1, accuracy: 1e-9)
        XCTAssertEqual(free.leftover.dx, 0, accuracy: 1e-9)
        XCTAssertEqual(free.leftover.dy, 0, accuracy: 1e-9)
        let stopped = ZoomGeometry.slid(rect, by: CGVector(dx: -0.5, dy: 0.3))
        XCTAssertEqual(stopped.rect.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(stopped.rect.maxY, 1, accuracy: 1e-9)
        XCTAssertEqual(stopped.leftover.dx, -0.3, accuracy: 1e-9)
        XCTAssertEqual(stopped.leftover.dy, 0.2, accuracy: 1e-9)
        XCTAssertEqual(stopped.rect.size, rect.size)
    }

    func testOnByDefaultSavedAndBackedUp() throws {
        let (source, sourceName) = makeDefaults()
        let zoom = MagicMouseZoom(defaults: source)
        XCTAssertTrue(zoom.scrollMoves)
        XCTAssertEqual(MagicMouseZoom.defaultScrollMoves, true)
        zoom.scrollMoves = false
        XCTAssertFalse(MagicMouseZoom(defaults: source).scrollMoves)
        let data = try SettingsBackup(defaults: source, domain: sourceName).export(launchAtLogin: false)
        let (target, targetName) = makeDefaults()
        try SettingsBackup(defaults: target, domain: targetName).restore(from: data)
        XCTAssertFalse(MagicMouseZoom(defaults: target).scrollMoves)
    }

    /// Sending clicks to what the zoom shows, and taking the scroll, need the event tap, so
    /// Accessibility, only while the whole-screen zoom stays put.
    func testNeedsAccessibilityOnlyWhileTheZoomStaysPut() {
        let zoom = MagicMouseZoom(defaults: makeDefaults().0)
        zoom.tapDetection = .pointerColors
        zoom.style = .wholeScreen
        zoom.motion = .stays
        zoom.isOn = true
        XCTAssertTrue(zoom.needsAccessibility)
        zoom.motion = .follows
        XCTAssertFalse(zoom.needsAccessibility)
        zoom.motion = .stays
        zoom.style = .lens
        XCTAssertFalse(zoom.needsAccessibility)
        zoom.style = .wholeScreen
        zoom.scrollMoves = false
        XCTAssertTrue(zoom.needsAccessibility, "Clicks still go to what the zoom shows")
        zoom.isOn = false
    }

    /// A click at a spot of the screen goes to the spot the zoom draws there.
    func testShownSpotIsWhatTheZoomDrawsThere() {
        let shown = CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.4)
        XCTAssertEqual(ZoomGeometry.shownSpot(CGPoint(x: 0, y: 0), in: shown), CGPoint(x: 0.2, y: 0.3))
        let middle = ZoomGeometry.shownSpot(CGPoint(x: 0.5, y: 0.5), in: shown)
        XCTAssertEqual(middle.x, 0.4, accuracy: 1e-9)
        XCTAssertEqual(middle.y, 0.5, accuracy: 1e-9)
        let corner = ZoomGeometry.shownSpot(CGPoint(x: 1, y: 1), in: shown)
        XCTAssertEqual(corner.x, 0.6, accuracy: 1e-9)
        XCTAssertEqual(corner.y, 0.7, accuracy: 1e-9)
    }

    /// Where the zoom keeps the pointer's spot under it, the spot shown is the spot itself.
    func testShownSpotAroundThePointerIsThePointer() {
        let pointer = CGPoint(x: 0.3, y: 0.8)
        let spot = ZoomGeometry.shownSpot(pointer, in: ZoomGeometry.wholeScreen(pointer: pointer, amount: 2.5))
        XCTAssertEqual(spot.x, pointer.x, accuracy: 1e-9)
        XCTAssertEqual(spot.y, pointer.y, accuracy: 1e-9)
    }

    /// A zoom that isn't zoomed in leaves every event where it is.
    func testUnzoomedLeavesEventsWhereTheyAre() {
        XCTAssertNil(ScreenZoom().shownSpot(at: CGPoint(x: 100, y: 100)))
    }

    /// A zoom that isn't zoomed in leaves the whole scroll to the app.
    func testUnzoomedLeavesTheScrollToTheApp() {
        let zoom = ScreenZoom()
        XCTAssertEqual(zoom.scroll(CGVector(dx: 12, dy: -30)), CGVector(dx: 12, dy: -30))
    }

    /// The app gets only the share of each way that wasn't used, in lines, fixed-point lines and points.
    func testScrollEventKeepsOnlyTheLeftover() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -40, wheel2: 20, wheel3: 0))
        // Lines first: setting them works out the fixed-point lines and points again.
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -4)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -4)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -40)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: 20)
        let scroll = ScrollEvent(event)
        XCTAssertEqual(scroll.delta, CGVector(dx: 20, dy: -40))
        scroll.keep(CGVector(dx: 0, dy: -10))
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), -10)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2), 0)
        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), -1, accuracy: 0.01)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis1), -1)
    }

    func testShareIsClampedAndWholeWhenThereIsNothing() {
        XCTAssertEqual(ScrollEvent.share(5, of: 0), 1)
        XCTAssertEqual(ScrollEvent.share(-3, of: 6), 0)
        XCTAssertEqual(ScrollEvent.share(3, of: 6), 0.5)
    }
}

/// Back and forward while zoomed: what a sideways swipe stops while scrolls slide the zoom.
@MainActor
final class ZoomSwipeBlockTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let name = "ZoomSwipeBlockTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return (defaults, name)
    }

    func testBlocksBothByDefaultSavedAndBackedUp() throws {
        let (source, sourceName) = makeDefaults()
        let zoom = MagicMouseZoom(defaults: source)
        XCTAssertEqual(zoom.swipeBlock, .both)
        XCTAssertEqual(MagicMouseZoom.defaultSwipeBlock, .both)
        zoom.swipeBlock = .buttonsSwipe
        XCTAssertEqual(MagicMouseZoom(defaults: source).swipeBlock, .buttonsSwipe)
        let data = try SettingsBackup(defaults: source, domain: sourceName).export(launchAtLogin: false)
        let (target, targetName) = makeDefaults()
        try SettingsBackup(defaults: target, domain: targetName).restore(from: data)
        XCTAssertEqual(MagicMouseZoom(defaults: target).swipeBlock, .buttonsSwipe)
    }

    func testEachChoiceStopsWhatItSays() {
        XCTAssertTrue(ZoomSwipeBlock.both.stopsButtonsSwipe)
        XCTAssertTrue(ZoomSwipeBlock.both.keepsSideways)
        XCTAssertTrue(ZoomSwipeBlock.buttonsSwipe.stopsButtonsSwipe)
        XCTAssertFalse(ZoomSwipeBlock.buttonsSwipe.keepsSideways)
        XCTAssertFalse(ZoomSwipeBlock.none.stopsButtonsSwipe)
        XCTAssertFalse(ZoomSwipeBlock.none.keepsSideways)
        XCTAssertEqual(Set(ZoomSwipeBlock.allCases.map(\.title)).count, 3)
    }

    /// Nothing is zoomed in, so Buttons' swipe goes on as usual.
    func testSwipesGoOnWhileNotZoomed() {
        let zoom = MagicMouseZoom(defaults: makeDefaults().0)
        XCTAssertFalse(zoom.stopsSwipeNavigation)
    }
}

/// Where the arrow is, for what's drawn by it, while a zoom sends events to what it shows.
@MainActor
final class PointerSpotTests: XCTestCase {
    override func tearDown() {
        PointerSpot.arrow = nil
        super.tearDown()
    }

    func testTheArrowWinsWhileEventsAreSentOn() {
        PointerSpot.arrow = CGPoint(x: 12, y: 34)
        XCTAssertEqual(PointerSpot.current, CGPoint(x: 12, y: 34))
    }

    func testMacOSsSpotOtherwise() {
        PointerSpot.arrow = nil
        XCTAssertEqual(PointerSpot.current, NSEvent.mouseLocation)
    }

    /// Event coordinates run down from the main display's top; screen points run up from its bottom.
    func testEventPointsTurnIntoScreenPoints() throws {
        let top = try XCTUnwrap(NSScreen.screens.first).frame.maxY
        XCTAssertEqual(PointerSpot.screenPoint(fromEvent: CGPoint(x: 5, y: 0)), CGPoint(x: 5, y: top))
        XCTAssertEqual(PointerSpot.screenPoint(fromEvent: CGPoint(x: 5, y: top)), CGPoint(x: 5, y: 0))
    }
}
