import CoreGraphics
import Metal
import MetalFX
import MetalPerformanceShaders

/// Enlarges part of a picture on the graphics chip, with Lanczos scaling or Apple's MetalFX, then
/// an unsharp mask, so edges stay crisper than the display's plain smoothing. Shared by the zoom and
/// its Preferences preview, so the preview shows exactly what the zoom draws.
///
/// Colors pass through untouched: the kernels work on the pixels' own values, with no color management.
@MainActor
final class SharpEnlarger {
    static let shared = SharpEnlarger()

    let device: MTLDevice
    let queue: MTLCommandQueue
    /// Whether this graphics chip runs MetalFX; without it a MetalFX choice shows smoothed.
    let runsMetalFX: Bool
    private let lanczos: MPSImageLanczosScale
    private let subtract: MPSImageSubtract
    private var blur: MPSImageGaussianBlur?
    /// MetalFX scalers and their input pictures, one per input and output size in use: the zoom on
    /// each display and the preview cards each keep theirs.
    private var metalFXStages: [MetalFXStage.Size: MetalFXStage] = [:]

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), MPSSupportsMTLDevice(device),
              let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        runsMetalFX = MTLFXSpatialScalerDescriptor.supportsDevice(device)
        lanczos = MPSImageLanczosScale(device: device)
        // Past the capture's edges, its edge pixels repeat rather than black.
        lanczos.edgeMode = .clamp
        subtract = MPSImageSubtract(device: device)
    }

    /// Whether this graphics chip can draw `enlargement`.
    func canDraw(_ enlargement: ZoomEnlargement) -> Bool {
        enlargement != .metalFX || runsMetalFX
    }

    /// Encodes `part` of `source` (units of it, from its top left) enlarged to fill `target`. MetalFX
    /// needs `target` usable as a render target; on a chip that can't run it, nothing is encoded.
    func encode(_ source: MTLTexture, part: CGRect, enlargement: ZoomEnlargement, into target: MTLTexture,
                on buffer: MTLCommandBuffer) {
        switch enlargement {
        case .lanczos(let sharpening):
            encodeLanczos(source, part: part, sharpening: sharpening, into: target, on: buffer)
        case .metalFX:
            encodeMetalFX(source, part: part, into: target, on: buffer)
        }
    }

    // MARK: Lanczos

    /// Lanczos scaling, then an unsharp mask of `sharpening`: the picture plus `sharpening` times its
    /// difference from a blur of it.
    private func encodeLanczos(_ source: MTLTexture, part: CGRect, sharpening: Double, into target: MTLTexture,
                               on buffer: MTLCommandBuffer) {
        let width = Double(source.width), height = Double(source.height)
        let crop = CGRect(x: part.minX * width, y: part.minY * height,
                          width: max(part.width * width, 1), height: max(part.height * height, 1))
        let scaleX = Double(target.width) / crop.width, scaleY = Double(target.height) / crop.height
        var transform = MPSScaleTransform(scaleX: scaleX, scaleY: scaleY,
                                          translateX: -crop.minX * scaleX, translateY: -crop.minY * scaleY)
        let scaled = temporary(like: target, on: buffer, reads: 2)
        withUnsafePointer(to: &transform) { transform in
            lanczos.scaleTransform = transform
            lanczos.encode(commandBuffer: buffer, sourceImage: MPSImage(texture: source, featureChannels: 4), destinationImage: scaled)
            lanczos.scaleTransform = nil
        }
        encodeUnsharpMask(scaled, scale: scaleY, sharpening: sharpening, into: target, on: buffer)
    }

    /// An unsharp mask on an already enlarged `picture`, written to `target`: the picture plus
    /// `sharpening` times its difference from a blur of it, the blur as wide as 0.8 of `scale` pixels.
    private func encodeUnsharpMask(_ picture: MPSImage, scale: Double, sharpening: Double, into target: MTLTexture,
                                   on buffer: MTLCommandBuffer) {
        let blurred = temporary(like: target, on: buffer, reads: 1)
        blurKernel(sigma: Float(max(scale * 0.8, 1))).encode(commandBuffer: buffer, sourceImage: picture, destinationImage: blurred)
        subtract.primaryScale = Float(1 + sharpening)
        subtract.secondaryScale = Float(sharpening)
        subtract.encode(commandBuffer: buffer, primaryImage: picture, secondaryImage: blurred,
                        destinationImage: MPSImage(texture: target, featureChannels: 4))
    }

    /// A picture the size of `target` that lives only while `buffer` runs, read `reads` times.
    private func temporary(like target: MTLTexture, on buffer: MTLCommandBuffer, reads: Int) -> MPSTemporaryImage {
        let descriptor = MPSImageDescriptor(channelFormat: .unorm8, width: target.width, height: target.height, featureChannels: 4)
        let image = MPSTemporaryImage(commandBuffer: buffer, imageDescriptor: descriptor)
        image.readCount = reads
        return image
    }

    /// The blur for `sigma`, made again only when it changes, as it does while the zoom grows.
    private func blurKernel(sigma: Float) -> MPSImageGaussianBlur {
        if let blur, blur.sigma == sigma { return blur }
        let blur = MPSImageGaussianBlur(device: device, sigma: sigma)
        blur.edgeMode = .clamp
        self.blur = blur
        return blur
    }

    // MARK: MetalFX

    /// The part, rounded to whole pixels of the capture, copied into a picture of exactly its size,
    /// enlarged by MetalFX, then sharpened into `target` with Sharper's unsharp mask. MetalFX reads
    /// past the content it's given, so the copy is exactly the part: pixels left over in a bigger
    /// picture would show along the edges.
    private func encodeMetalFX(_ source: MTLTexture, part: CGRect, into target: MTLTexture, on buffer: MTLCommandBuffer) {
        guard runsMetalFX else { return }
        let crop = PixelRect(part, width: source.width, height: source.height)
        let size = MetalFXStage.Size(inputWidth: crop.width, inputHeight: crop.height,
                                     outputWidth: target.width, outputHeight: target.height)
        guard let stage = metalFXStage(size), let blit = buffer.makeBlitCommandEncoder() else { return }
        blit.copy(from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: crop.x, y: crop.y, z: 0),
                  sourceSize: MTLSize(width: crop.width, height: crop.height, depth: 1),
                  to: stage.input, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        blit.endEncoding()
        stage.scaler.colorTexture = stage.input
        stage.scaler.outputTexture = stage.enlarged
        stage.scaler.inputContentWidth = crop.width
        stage.scaler.inputContentHeight = crop.height
        stage.scaler.encode(commandBuffer: buffer)
        let scale = Double(target.height) / Double(crop.height)
        encodeUnsharpMask(MPSImage(texture: stage.enlarged, featureChannels: 4), scale: scale,
                          sharpening: Self.metalFXSharpening, into: target, on: buffer)
    }

    /// Sharper's strength. Against the Mac's own drawing of the same text, MetalFX with it came out
    /// almost as crisp as Sharper and a little closer to the real text, at 2× and 3×.
    private static let metalFXSharpening = 1.0

    /// The scaler and input picture for `size`, made the first time it's needed (about a quarter of a
    /// millisecond, measured on an M4 Max). Kept for the sizes in use; a zoom that grows asks for new
    /// sizes each frame, so the oldest are let go.
    private func metalFXStage(_ size: MetalFXStage.Size) -> MetalFXStage? {
        if let stage = metalFXStages[size] { return stage }
        guard let stage = MetalFXStage(size, device: device) else { return nil }
        if metalFXStages.count >= Self.metalFXStagesKept { metalFXStages.removeAll() }
        metalFXStages[size] = stage
        return stage
    }

    /// Enough for a zoom on each of a few displays and the preview cards.
    private static let metalFXStagesKept = 8
}

/// A MetalFX spatial scaler for one input and output size, with the input picture it reads and
/// the enlarged picture it writes, which the sharpening then reads.
private struct MetalFXStage {
    struct Size: Hashable {
        let inputWidth: Int, inputHeight: Int, outputWidth: Int, outputHeight: Int
    }

    let scaler: MTLFXSpatialScaler
    let input: MTLTexture
    let enlarged: MTLTexture

    init?(_ size: Size, device: MTLDevice) {
        let descriptor = MTLFXSpatialScalerDescriptor()
        descriptor.inputWidth = size.inputWidth
        descriptor.inputHeight = size.inputHeight
        descriptor.outputWidth = size.outputWidth
        descriptor.outputHeight = size.outputHeight
        descriptor.colorTextureFormat = .bgra8Unorm
        descriptor.outputTextureFormat = .bgra8Unorm
        // The capture's values are the display's own gamma-encoded colors, not linear light.
        descriptor.colorProcessingMode = .perceptual
        guard let scaler = descriptor.makeSpatialScaler(device: device) else { return nil }
        let texture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size.inputWidth,
                                                               height: size.inputHeight, mipmapped: false)
        texture.usage = scaler.colorTextureUsage
        texture.storageMode = .private
        let output = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size.outputWidth,
                                                              height: size.outputHeight, mipmapped: false)
        output.usage = scaler.outputTextureUsage.union(.shaderRead)
        output.storageMode = .private
        guard let input = device.makeTexture(descriptor: texture), let enlarged = device.makeTexture(descriptor: output) else { return nil }
        self.scaler = scaler
        self.input = input
        self.enlarged = enlarged
    }
}

/// A part of a picture (units of it, from its top left) on whole pixels: at least one each way,
/// and inside the picture.
struct PixelRect: Equatable {
    let x: Int, y: Int, width: Int, height: Int

    init(x: Int, y: Int, width: Int, height: Int) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }

    init(_ part: CGRect, width: Int, height: Int) {
        let (x, w) = Self.span(start: part.minX, length: part.width, of: width)
        let (y, h) = Self.span(start: part.minY, length: part.height, of: height)
        self.init(x: x, y: y, width: w, height: h)
    }

    /// One axis: the start and length in whole pixels of `total`, kept inside it.
    private static func span(start: CGFloat, length: CGFloat, of total: Int) -> (Int, Int) {
        let pixels = min(max(Int((length * CGFloat(total)).rounded()), 1), total)
        let first = min(max(Int((start * CGFloat(total)).rounded()), 0), total - pixels)
        return (first, pixels)
    }
}
