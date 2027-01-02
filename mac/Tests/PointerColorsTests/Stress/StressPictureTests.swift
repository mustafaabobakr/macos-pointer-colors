import AppKit
import Metal
import XCTest
@testable import PointerColors

/// Pictures of what the app draws, written as raw pixels, so two versions of it can be held against each other.
/// Set POINTER_STRESS_PICTURES to a folder for each version, then compare the files.
@MainActor
final class StressPictureTests: XCTestCase {
    private var folder = URL.temporaryDirectory

    override func setUp() async throws {
        try Stress.require()
        guard let path = ProcessInfo.processInfo.environment["POINTER_STRESS_PICTURES"] else { throw XCTSkip("Set POINTER_STRESS_PICTURES to a folder") }
        folder = URL(filePath: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        Stress.useFreshSettings(during: self)
    }

    /// Strokes of each look, short and long, crossing themselves, with a see-through edge: while they grow, and done.
    func testLaser() throws {
        for look in LaserLook.allCases {
            for length in [30, 96, 97, 98, 130, 194, 300, 1_200] {
                try drawStroke(look, length: length, edge: nil)
                try drawStroke(look, length: length, edge: 1)
                try drawStroke(look, length: length, edge: 0.45)
            }
        }
    }

    private func drawStroke(_ look: LaserLook, length: Int, edge: Double?) throws {
        var style = HighlightStyle()
        (style.laserLook, style.laserOutlined, style.laserOutlineOpacity, style.laserSize) = (look, edge != nil, edge ?? 1, 1.55)
        let view = LaserLayerView(frame: CGRect(x: 0, y: 0, width: 1_200, height: 800))
        view.startStroke(at: point(0), style: style, time: 0)
        for step in 1...length { view.extendStroke(to: point(step), style: style, time: Double(step) / 125) }
        let name = "laser-\(look.rawValue)-\(edge.map { "edge\(Int($0 * 100))" } ?? "plain")-\(length)"
        try write(XCTUnwrap(view.layer), named: name + "-growing", size: view.frame.size)
        view.joinStroke()
        try write(XCTUnwrap(view.layer), named: name + "-done", size: view.frame.size)
    }

    private func point(_ step: Int) -> CGPoint {
        let turn = Double(step) * 0.06
        return CGPoint(x: 600 + cos(turn) * 480 * sin(turn * 0.21 + 0.6), y: 400 + sin(turn * 1.3) * 320)
    }

    private func write(_ layer: CALayer, named name: String, size: CGSize) throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice()), queue = try XCTUnwrap(device.makeCommandQueue())
        let scale = 2.0, width = Int(size.width * scale), height = Int(size.height * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: width, height: height)
        root.backgroundColor = CGColor(srgbRed: 0.35, green: 0.4, blue: 0.5, alpha: 1)
        layer.removeFromSuperlayer()
        layer.anchorPoint = .zero
        layer.position = .zero
        layer.transform = CATransform3DMakeScale(scale, scale, 1)
        root.addSublayer(layer)
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        renderer.layer = root
        renderer.bounds = root.frame
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        let last = try XCTUnwrap(queue.makeCommandBuffer())
        last.commit()
        last.waitUntilCompleted()
        let drawn = pixels(of: texture)
        XCTAssertTrue(drawn.withUnsafeBytes { bytes in Set(bytes.bindMemory(to: UInt32.self)).count > 20 }, "\(name) has something drawn in it")
        try drawn.write(to: folder.appending(path: "\(name)-\(width)x\(height).bgra"))
    }

    private func pixels(of texture: MTLTexture) -> Data {
        var data = Data(count: texture.width * texture.height * 4)
        data.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return data
    }

    /// Every page of Preferences and the menu, with the settings a new user has and with everything switched on.
    func testPages() throws {
        UserDefaults.standard.register(defaults: ["lastUpdateCheck": Date.now])
        _ = StressUITests.runsWithoutABundle
        CommandLine.arguments.append(ScreenshotRenderer.flag)
        let model = AppModel()
        model.tracksBatteryHistory = false
        // Opening the menu looks for a paired mouse over Bluetooth, which macOS allows only inside the app.
        model.reconnectsMouseOnMenuOpen = false
        _ = model.automation
        try drawPages(model, named: "off")
        (model.highlight.pulseOn, model.highlight.laserOn, model.highlight.showsRing, model.highlight.shrinksOnPress) = (true, true, true, true)
        (model.highlight.pulseShowsHold, model.highlight.laserShotOn, model.highlight.laserNeedsKeys) = (true, true, true)
        (model.battery.alertsOn, model.battery.remindsAgain) = (true, true)
        (model.menuShowsCurrentPair, model.scale) = (true, 2.5)
        try drawPages(model, named: "on")
        CommandLine.arguments.removeAll { $0 == ScreenshotRenderer.flag }
    }

    private func drawPages(_ model: AppModel, named state: String) throws {
        // The update page changes the model, and What's New is as long as the changelog.
        for (name, view, height) in ScreenshotRenderer.screens(model) where !["update", "preferences-whatsNew"].contains(name) {
            let host = ScreenshotRenderer.makeHost(view(), height: height)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.appearance = NSAppearance(named: .darkAqua)
            Stress.pump(0.25)
            let picture = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            try Data(bytes: XCTUnwrap(picture.bitmapData), count: picture.bytesPerRow * picture.pixelsHigh)
                .write(to: folder.appending(path: "page-\(state)-\(name)-\(picture.pixelsWide)x\(picture.pixelsHigh).bgra"))
        }
    }

    /// Each way to enlarge, several frames in a row so any kept pictures are used again: at every amount of zoom, near the edges and
    /// growing in, on a whole display and in lenses of odd sizes.
    func testZoom() throws {
        let enlarger = try XCTUnwrap(SharpEnlarger.shared)
        let picture = try XCTUnwrap(StressModelTests.desktopLikePicture(width: 1_920, height: 1_080))
        let source = try texture(1_920, 1_080, on: enlarger.device), bytes = try XCTUnwrap(picture.dataProvider?.data as Data?)
        bytes.withUnsafeBytes { source.replace(region: MTLRegionMake2D(0, 0, 1_920, 1_080), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: picture.bytesPerRow) }
        for (width, height) in [(1_920, 1_080), (600, 450), (333, 777), (1_117, 641), (64, 9)] {
            let target = try texture(width, height, on: enlarger.device)
            for way in ZoomUpscaling.allCases {
                guard let enlargement = way.enlargement, enlarger.canDraw(enlargement) else { continue }
                for amount in [1.0, 1.02, 1.1, 1.5, 2, 2.5, 3.7, 5] {
                    // A lens shows as many of the display's pixels as it has, divided by the zoom.
                    let size = CGSize(width: Double(width) / 1_920 / amount, height: Double(height) / 1_080 / amount)
                    for (spot, name) in [(CGPoint.zero, "corner"), (CGPoint(x: (1 - size.width) * 0.61, y: (1 - size.height) * 0.37), "middle"), (CGPoint(x: 1 - size.width, y: 1 - size.height), "end")] {
                        let buffer = try XCTUnwrap(enlarger.queue.makeCommandBuffer())
                        enlarger.encode(source, part: CGRect(origin: spot, size: size), enlargement: enlargement, into: target, on: buffer)
                        buffer.commit()
                        buffer.waitUntilCompleted()
                        XCTAssertNil(buffer.error)
                        try pixels(of: target).write(to: folder.appending(path: "zoom-\(way.rawValue)-\(Int(amount * 100))-\(name)-\(width)x\(height).bgra"))
                    }
                }
            }
        }
    }

    private func texture(_ width: Int, _ height: Int, on device: MTLDevice) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .shared
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }
}
