// Where a 4K sharpened zoom's graphics memory goes: one MPS kernel at a time, whole and in bands, with the pixels compared.
import Foundation
import Metal
import MetalPerformanceShaders
let device = MTLCreateSystemDefaultDevice()!, queue = device.makeCommandQueue()!
let w = 3840, h = 2160
func foot() -> Double { var i = rusage_info_v6(); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) } }; return Double(i.ri_phys_footprint) / 1_048_576 }
func texture(_ shared: Bool = true) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = shared ? .shared : .private; return device.makeTexture(descriptor: d)! }
let source = texture(), target = texture()
var px = [UInt8](repeating: 255, count: w * h * 4); var seed: UInt32 = 1
for y in 0..<h { for x in 0..<w { let o = (y * w + x) * 4; seed = seed &* 1664525 &+ 1013904223; let text = ((x / 3) ^ (y / 5)) & 7 == 0; px[o] = text ? 20 : UInt8(x & 255); px[o+1] = text ? 30 : UInt8(y & 255); px[o+2] = text ? 40 : UInt8(truncatingIfNeeded: seed >> 24) } }
source.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w * 4)
func read() -> [UInt8] { var out = [UInt8](repeating: 0, count: w * h * 4); target.getBytes(&out, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0); return out }
let way = CommandLine.arguments[1], bands = Int(CommandLine.arguments[2])!, frames = 60
let lanczos = MPSImageLanczosScale(device: device); lanczos.edgeMode = .clamp
let blur = MPSImageGaussianBlur(device: device, sigma: 1.6); blur.edgeMode = .clamp
if CommandLine.arguments.contains("reduced") { lanczos.options = .allowReducedPrecision }
var transform = MPSScaleTransform(scaleX: 2, scaleY: 2, translateX: -1920, translateY: -1080)
if CommandLine.arguments.contains("list") { print("kernels made \(Int(foot())) MB, metal \(device.currentAllocatedSize / 1_048_576)") }
let base = foot(), start = Date(); var most = 0.0, gpu = 0.0
for _ in 0..<frames {
    autoreleasepool {
        let buffer = queue.makeCommandBuffer()!
        for band in 0..<bands {
            let top = h * band / bands, bottom = h * (band + 1) / bands
            let clip = MTLRegionMake2D(0, top, w, bottom - top)
            if way == "lanczos" { withUnsafePointer(to: &transform) { var t = $0.pointee; t.translateY -= Double(top); withUnsafePointer(to: &t) { lanczos.scaleTransform = $0 }; lanczos.clipRect = clip; withUnsafePointer(to: &t) { p in lanczos.scaleTransform = p; lanczos.encode(commandBuffer: buffer, sourceTexture: source, destinationTexture: target) } } }
            else if way == "blit" { let b = buffer.makeBlitCommandEncoder()!; b.copy(from: source, to: target); b.endEncoding() }
            else if way == "none" { }
            else { blur.clipRect = clip; blur.offset = MPSOffset(x: 0, y: top, z: 0); blur.encode(commandBuffer: buffer, sourceTexture: source, destinationTexture: target) }
        }
        buffer.commit(); buffer.waitUntilCompleted(); gpu += buffer.gpuEndTime - buffer.gpuStartTime
    }
    most = max(most, foot())
}
if CommandLine.arguments.contains("list") { print("after \(Int(foot())) MB, metal \(device.currentAllocatedSize / 1_048_576)"); let p = Process(); p.executableURL = URL(filePath: "/usr/bin/footprint"); p.arguments = ["\(getpid())"]; try! p.run(); p.waitUntilExit() }
let result = read(), path = FileManager.default.temporaryDirectory.appending(path: "zmem-\(way).raw").path
if bands == 1 && !CommandLine.arguments.contains("reduced") { try! Data(result).write(to: URL(filePath: path)) }
let whole = [UInt8](try! Data(contentsOf: URL(filePath: path))); var differ = 0, worst = 0
for i in 0..<result.count where result[i] != whole[i] { differ += 1; worst = max(worst, abs(Int(result[i]) - Int(whole[i]))) }
print("\(way) in \(bands) band(s)\(CommandLine.arguments.contains("reduced") ? " reduced" : ""): +\(Int(most - base)) MB, graphics \(String(format: "%.2f", gpu / Double(frames) * 1000)) ms a frame, values that differ \(differ) max \(worst)")
