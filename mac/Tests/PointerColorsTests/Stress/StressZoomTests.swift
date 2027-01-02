import AppKit
import IOSurface
import Metal
import XCTest
@testable import PointerColors

/// Smart zoom's own drawing on a 4K display, for each way to enlarge the picture: processor time, graphics time and
/// graphics memory while it runs, and what's left afterwards. The screen isn't captured; made-up frames stand in.
@MainActor
final class StressZoomTests: XCTestCase {
    override func setUp() async throws {
        try Stress.require()
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    private static let width = 3_840, height = 2_160

    /// Three frames, as the capture hands over.
    private static func frames() throws -> [HeldFrame] {
        let picture = try XCTUnwrap(StressModelTests.desktopLikePicture(width: width, height: height))
        return try (0..<3).map { _ in
            let surface = try XCTUnwrap(IOSurfaceCreate([kIOSurfaceWidth: width, kIOSurfaceHeight: height, kIOSurfaceBytesPerElement: 4,
                                                         kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA] as CFDictionary))
            IOSurfaceLock(surface, [], nil)
            let context = CGContext(data: IOSurfaceGetBaseAddress(surface), width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: IOSurfaceGetBytesPerRow(surface), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            context?.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            IOSurfaceUnlock(surface, [], nil)
            return HeldFrame(surface)
        }
    }

    func testEachWayToEnlarge() throws {
        let frames = try Self.frames(), enlarger = try XCTUnwrap(SharpEnlarger.shared)
        let screen = NSScreen.screens[0], size = CGSize(width: Self.width, height: Self.height)
        for way in ZoomUpscaling.allCases {
            guard let enlargement = way.enlargement, enlarger.canDraw(enlargement) else { continue }
            let sharpener = try XCTUnwrap(ZoomSharpener())
            let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            view.layer?.addSublayer(sharpener.layer)
            sharpener.layer.frame = view.bounds
            let panel = ScreenZoom.makePanel(frame: screen.frame, sharingType: .none)
            panel.alphaValue = 0.02
            panel.contentView = view
            panel.orderFrontRegardless()
            Stress.pump(0.2)
            Stress.report("zoom.\(way.rawValue) before", ["metal_MB": megabytes(enlarger), "foot_MB": Stress.Usage.now().footprint])
            var number = 0
            func draw(_ part: CGRect) {
                number += 1
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                sharpener.show(frames[number % 3], number: number, part: part, size: size, enlargement: enlargement)
                CATransaction.commit()
            }
            let part = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
            Stress.scene("zoom.\(way.rawValue) 2x, 60 frames a second") { for _ in 0..<120 { draw(part); Stress.pump(1.0 / 60) } }
            Stress.report("zoom.\(way.rawValue) while drawing", ["metal_MB": megabytes(enlarger), "foot_MB": Stress.Usage.now().footprint,
                                                                 "peak_MB": Stress.Usage.now().peak])
            Stress.scene("zoom.\(way.rawValue) nothing new to draw") { Stress.pump(1) }
            sharpener.reset()
            sharpener.layer.removeFromSuperlayer()
            panel.orderOut(nil)
            enlarger.releaseCaches()
            Stress.pump(2)
            Stress.report("zoom.\(way.rawValue) 2 s after", ["metal_MB": megabytes(enlarger), "foot_MB": Stress.Usage.now().footprint])
        }
    }

    /// The same pictures drawn into a plain texture, one at a time and three on their way at once, to see which step holds the memory.
    func testWhereZoomMemoryGoes() throws {
        let enlarger = try XCTUnwrap(SharpEnlarger.shared), device = enlarger.device
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Self.width, height: Self.height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        let source = try XCTUnwrap(device.makeTexture(descriptor: descriptor)), target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let part = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        for (name, enlargement) in [("lanczos only", ZoomEnlargement.lanczos(sharpening: 0)), ("lanczos + sharpen", .lanczos(sharpening: 1)), ("metalFX + sharpen", .metalFX)] {
            for inFlight in [1, 3] {
                enlarger.releaseCaches()
                Stress.pump(1.6)
                let before = Stress.Usage.now().footprint, metal = megabytes(enlarger)
                var waiting: [MTLCommandBuffer] = [], most = 0.0
                for _ in 0..<30 {
                    let buffer = try XCTUnwrap(enlarger.queue.makeCommandBuffer())
                    enlarger.encode(source, part: part, enlargement: enlargement, into: target, on: buffer)
                    buffer.commit()
                    waiting.append(buffer)
                    if waiting.count >= inFlight { waiting.removeFirst().waitUntilCompleted() }
                    most = max(most, Stress.Usage.now().footprint)
                }
                waiting.forEach { $0.waitUntilCompleted() }
                Stress.report("zoom.memory \(name), \(inFlight) at once", ["foot_change_MB": Stress.Usage.now().footprint - before, "most_MB": most - before,
                                                                           "metal_change_MB": megabytes(enlarger) - metal])
            }
        }
    }

    private func megabytes(_ enlarger: SharpEnlarger) -> Double { Double(enlarger.device.currentAllocatedSize) / 1_048_576 }

    /// Zooming in and out fifty times as fast as it goes, with the real capture turned away: what's asked of it must all be let go.
    func testZoomGeometryAtFullSpeed() {
        Stress.each("zoom.geometry for one frame", count: 10_000) {
            let around = ZoomGeometry.wholeScreen(pointer: CGPoint(x: 0.3, y: 0.7), amount: 2)
            _ = ZoomGeometry.slid(around, by: CGVector(dx: 0.01, dy: 0.01))
            _ = ZoomGeometry.layerRect(around)
        }
    }
}
