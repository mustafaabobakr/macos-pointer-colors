import AppKit
import CoreVideo
import Foundation
import IOSurface
import Metal
import Testing
@testable import PointerColors

@Suite("Zoom memory and rendering optimizations")
struct ZoomMemoryOptimizationTests {
    @Test func `ZoomAnimation eases out in both directions and reverses without jumping`() {
        var animation = ZoomAnimation(length: 1.0)
        animation.target = 1
        animation.advance(by: 0.5)
        #expect(animation.eased > 0.8) // fast start, gentle settle on zoom-in

        animation.advance(by: 0.5)
        #expect(animation.eased == 1)

        // Zoom-out also uses ease-out (fast start, gentle settle into 0).
        animation.target = 0
        animation.advance(by: 0.5)
        #expect(animation.eased < 0.2)

        // Reversing mid-animation preserves the current eased value with no discontinuity.
        let beforeFlip = animation.eased
        animation.target = 1
        #expect(abs(animation.eased - beforeFlip) < 1e-9)
    }

    @Test func `LensGlide tracks settled state through easing, snap, and reset`() {
        var glide = LensGlide()
        #expect(glide.isSettled)

        _ = glide.step(toward: CGVector(dx: 0, dy: 0), after: 0, snaps: false)
        #expect(glide.isSettled)

        _ = glide.step(toward: CGVector(dx: 100, dy: 0), after: 0.01, snaps: false)
        #expect(!glide.isSettled)

        // Large elapsed time converges within 0.25 pt and settles.
        let final = glide.step(toward: CGVector(dx: 100, dy: 0), after: 2.0, snaps: false)
        #expect(final == CGVector(dx: 100, dy: 0))
        #expect(glide.isSettled)

        // Snap settles immediately even from a far target.
        _ = glide.step(toward: CGVector(dx: -80, dy: 40), after: 0.001, snaps: true)
        #expect(glide.isSettled)

        glide.reset()
        #expect(glide.isSettled)
    }

    @MainActor
    @Test func `ZoomSharpener triple-buffers drawables and shrinks drawableSize on reset`() throws {
        let sharpener = try #require(ZoomSharpener())
        #expect(sharpener.layer.maximumDrawableCount == 3)

        let surface = try #require(IOSurfaceCreate([
            kIOSurfaceWidth: 64,
            kIOSurfaceHeight: 64,
            kIOSurfaceBytesPerElement: 4,
            kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA,
        ] as CFDictionary))
        sharpener.show(HeldFrame(surface), number: 1, part: CGRect(x: 0, y: 0, width: 1, height: 1),
                       size: CGSize(width: 256, height: 128), enlargement: .lanczos(sharpening: 0.5))
        #expect(sharpener.layer.drawableSize == CGSize(width: 256, height: 128))

        sharpener.hide()
        #expect(!sharpener.isShowing)
        #expect(sharpener.layer.isHidden)

        sharpener.reset()
        #expect(sharpener.layer.drawableSize == CGSize(width: 1, height: 1))
    }

    @MainActor
    @Test func `SharpEnlarger caps MetalFX stages at 2, skips cache for previews, and releases all on idle`() throws {
        let enlarger = try #require(SharpEnlarger.shared)
        guard enlarger.runsMetalFX else { return }
        enlarger.releaseCaches()
        #expect(enlarger.cachedMetalFXStageCount == 0)

        func makeTex(_ width: Int, _ height: Int) throws -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
            return try #require(enlarger.device.makeTexture(descriptor: desc))
        }

        // One-shot preview render with cache: false leaves 0 cached stages.
        let src = try makeTex(128, 128)
        let dst = try makeTex(256, 256)
        let previewBuf = try #require(enlarger.queue.makeCommandBuffer())
        enlarger.encode(src, part: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), enlargement: .metalFX,
                        into: dst, on: previewBuf, cache: false)
        previewBuf.commit()
        previewBuf.waitUntilCompleted()
        #expect(enlarger.cachedMetalFXStageCount == 0)

        // Three distinct cached sizes stay capped at 2 stages.
        for fraction in [0.4, 0.5, 0.6] {
            let buf = try #require(enlarger.queue.makeCommandBuffer())
            enlarger.encode(src, part: CGRect(x: 0, y: 0, width: fraction, height: fraction), enlargement: .metalFX,
                            into: dst, on: buf, cache: true)
            buf.commit()
            buf.waitUntilCompleted()
        }
        #expect(enlarger.cachedMetalFXStageCount == 2)

        enlarger.releaseCaches()
        #expect(enlarger.cachedMetalFXStageCount == 0)
    }

    @MainActor
    @Test func `SharpEnlarger preserves BGRA channel order when sharpening tapers to zero at 1x`() throws {
        let enlarger = try #require(SharpEnlarger.shared)
        // Non-gray BGRA color where B (220) != R (30) so any RGBA/BGRA channel swap is caught immediately.
        let bgra: [UInt8] = [220, 160, 30, 255]
        func makeSurface(_ fill: [UInt8]) throws -> IOSurfaceRef {
            let surface = try #require(IOSurfaceCreate([
                kIOSurfaceWidth: 64,
                kIOSurfaceHeight: 64,
                kIOSurfaceBytesPerElement: 4,
                kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA,
            ] as CFDictionary))
            IOSurfaceLock(surface, [], nil)
            defer { IOSurfaceUnlock(surface, [], nil) }
            let base = IOSurfaceGetBaseAddress(surface).assumingMemoryBound(to: UInt8.self)
            let row = IOSurfaceGetBytesPerRow(surface)
            for y in 0..<64 {
                for x in 0..<64 {
                    for c in 0..<4 { base[y * row + x * 4 + c] = fill[c] }
                }
            }
            return surface
        }
        func makeTex(_ surface: IOSurfaceRef) throws -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
            desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
            return try #require(enlarger.device.makeTexture(descriptor: desc, iosurface: surface, plane: 0))
        }

        let src = try makeSurface(bgra)
        let dst = try makeSurface([0, 0, 0, 255])
        let buf = try #require(enlarger.queue.makeCommandBuffer())
        // part = full 1x rect -> scale = 1.0 -> tapered sharpening = 0.
        enlarger.encode(try makeTex(src), part: CGRect(x: 0, y: 0, width: 1, height: 1),
                        enlargement: .lanczos(sharpening: 1.0), into: try makeTex(dst), on: buf)
        buf.commit()
        buf.waitUntilCompleted()

        IOSurfaceLock(dst, .readOnly, nil)
        defer { IOSurfaceUnlock(dst, .readOnly, nil) }
        let base = IOSurfaceGetBaseAddress(dst).assumingMemoryBound(to: UInt8.self)
        let offset = 32 * IOSurfaceGetBytesPerRow(dst) + 32 * 4
        let got = Array(UnsafeBufferPointer(start: base + offset, count: 4))
        #expect(got == bgra)
    }

    @MainActor
    @Test func `ScreenZoom panel disables automatic window animations so orderOut has no shrink-fade ghost`() {
        let panel = ScreenZoom.makePanel(frame: CGRect(x: 0, y: 0, width: 800, height: 600), sharingType: .readOnly)
        #expect(panel.animationBehavior == .none)
        #expect(!panel.hasShadow)
        #expect(panel.ignoresMouseEvents)
    }

    /// The sharpening works through these one at a time, so a row missed or done twice would show as a line across the zoom.
    @Test(arguments: [1, 9, 319, 320, 321, 450, 777, 1_080, 1_692, 2_160, 2_880, 4_320])
    func `Strips cover every row once, and none is too tall`(rows: Int) {
        let strips = PictureStrips.rows(of: rows)
        #expect(strips.flatMap { Array($0) } == Array(0..<rows))
        #expect(strips.allSatisfy { !$0.isEmpty && $0.count <= PictureStrips.height })
    }
}
