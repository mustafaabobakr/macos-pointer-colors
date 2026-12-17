// IOSurface references are safe from any thread; the module just isn't annotated.
@preconcurrency import IOSurface
import Metal
import QuartzCore

/// Shows the part of a screen capture a zoom shows at the zoom's own pixel size, enlarged by
/// `SharpEnlarger` (Lanczos and sharpening, or MetalFX), in a Metal layer of its own.
///
/// Each picture shows in the same display frame as the lens moves or grows, so it always matches
/// where the lens is: the layer presents with the frame's other changes. The main thread only queues
/// the drawing on the graphics chip, well under a millisecond, and never waits for it to finish.
///
/// Colors pass through untouched: the layer has no color profile, so the window server takes its
/// pixels to be in the display's own colors, like the capture's.
@MainActor
final class ZoomSharpener {
    /// Sits over the capture, filling the zoom; hidden until it shows a picture.
    let layer = CAMetalLayer()
    /// Whether the layer shows a picture of the capture.
    private(set) var isShowing = false
    /// How many pictures it has drawn.
    private(set) var picturesDrawn = 0
    private let enlarger: SharpEnlarger
    /// Cached Metal textures keyed by IOSurfaceID so SCStream's rotating surface pool doesn't
    /// recreate IOGPU resources every frame.
    private var textureCache: [IOSurfaceID: MTLTexture] = [:]
    private var textureOrder: [IOSurfaceID] = []
    private static let maxCachedTextures = 4
    /// What the last picture was, to skip drawing the same one again.
    private var lastJob: Job?

    private struct Job: Equatable {
        let frame: Int
        let part: CGRect
        let size: CGSize
        let enlargement: ZoomEnlargement
    }

    init?() {
        guard let enlarger = SharpEnlarger.shared else { return nil }
        self.enlarger = enlarger
        layer.device = enlarger.device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = nil
        // The sharpening writes straight into the layer's pictures.
        layer.framebufferOnly = false
        layer.isOpaque = true
        // Triple-buffered while zoomed for stutter-free 120 Hz ProMotion animation; reset()/finish() frees all drawables.
        layer.maximumDrawableCount = 3
        layer.presentsWithTransaction = true
        layer.isHidden = true
    }

    /// Whether this graphics chip can draw `enlargement`; MetalFX needs a chip that runs it.
    func canDraw(_ enlargement: ZoomEnlargement) -> Bool {
        enlarger.canDraw(enlargement)
    }

    /// Shows `part` (units of the capture, from its top left) of `frame` drawn at `size` pixels by
    /// `enlargement`. Always presents with the active CoreAnimation transaction so unhiding the
    /// Metal layer and clearing `imageLayer.contents` commit atomically with zero transparent flash.
    func show(_ frame: HeldFrame, number: Int, part: CGRect, size: CGSize, enlargement: ZoomEnlargement) {
        let size = CGSize(width: max(size.width.rounded(), 1), height: max(size.height.rounded(), 1))
        let job = Job(frame: number, part: part, size: size, enlargement: enlargement)
        guard job != lastJob else { return }
        autoreleasepool {
            if layer.drawableSize != size { layer.drawableSize = size }
            guard let texture = texture(of: frame), let drawable = layer.nextDrawable(),
                  let buffer = enlarger.queue.makeCommandBuffer() else { return }
            lastJob = job
            enlarger.encode(texture, part: part, enlargement: enlargement, into: drawable.texture, on: buffer)
            // The frame stays held while it's read, so the capture can't paint over it meanwhile.
            buffer.addCompletedHandler { _ in withExtendedLifetime(frame) {} }
            buffer.commit()
            buffer.waitUntilScheduled()
            drawable.present()
            layer.isHidden = false
            isShowing = true
            picturesDrawn += 1
        }
    }

    /// Temporarily hides the Metal layer (e.g. during zoom grow/shrink animation) without dropping cached textures.
    func hide() {
        guard isShowing || !layer.isHidden else { return }
        layer.isHidden = true
        isShowing = false
        lastJob = nil
    }

    /// Hides the layer until the next picture, shrinks its drawable backing to release IOSurfaces,
    /// and forgets the frames it drew from.
    func reset() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.isHidden = true
        layer.drawableSize = CGSize(width: 1, height: 1)
        CATransaction.commit()
        isShowing = false
        lastJob = nil
        textureCache.removeAll()
        textureOrder.removeAll()
    }

    private func texture(of frame: HeldFrame) -> MTLTexture? {
        let surface = frame.surface
        let width = IOSurfaceGetWidth(surface)
        let height = IOSurfaceGetHeight(surface)
        let surfaceID = IOSurfaceGetID(surface)
        if let cached = textureCache[surfaceID], cached.width == width, cached.height == height {
            return cached
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = enlarger.device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0) else { return nil }
        if textureCache[surfaceID] == nil {
            if textureOrder.count >= Self.maxCachedTextures, let oldest = textureOrder.first {
                textureOrder.removeFirst()
                textureCache.removeValue(forKey: oldest)
            }
            textureOrder.append(surfaceID)
        }
        textureCache[surfaceID] = texture
        return texture
    }
}
