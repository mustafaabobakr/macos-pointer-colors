// zblit <w> <h> <mode> <frames> <limit>: what macOS charges a program for using the graphics chip at all, even for one small copy.
import Foundation
import Metal
func foot() -> Int { var i = rusage_info_v6(); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) } }; return Int(i.ri_phys_footprint / 1_048_576) }
let a = CommandLine.arguments; let w = Int(a[1])!, h = Int(a[2])!, mode = a[3], count = Int(a[4])!, limit = Int(a[5])!
let device = MTLCreateSystemDefaultDevice()!, queue = limit > 0 ? device.makeCommandQueue(maxCommandBufferCount: limit)! : device.makeCommandQueue()!
func texture(_ m: MTLStorageMode) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = m; return device.makeTexture(descriptor: d)! }
let s = texture(.private), t = texture(.private)
let lib = try! device.makeLibrary(source: "#include <metal_stdlib>\nusing namespace metal; kernel void k(texture2d<half, access::read> a [[texture(0)]], texture2d<half, access::write> b [[texture(1)]], uint2 p [[thread_position_in_grid]]) { b.write(a.read(p), p); }", options: nil)
let pipe = try! device.makeComputePipelineState(function: lib.makeFunction(name: "k")!)
let b0 = foot(); var line = "\(mode) \(w)x\(h) limit \(limit):  start \(b0)"
for f in 1...count {
    autoreleasepool {
        let b = queue.makeCommandBuffer()!
        if mode == "blit" { let e = b.makeBlitCommandEncoder()!; e.copy(from: s, to: t); e.endEncoding() }
        else { let e = b.makeComputeCommandEncoder()!; e.setComputePipelineState(pipe); e.setTexture(s, index: 0); e.setTexture(t, index: 1); e.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 32, depth: 1)); e.endEncoding() }
        b.commit(); b.waitUntilCompleted()
    }
    if [1, 2, 10, count].contains(f) { line += "  after \(f): +\(foot() - b0)" }
}
sleep(3); print(line + "  3 s later: +\(foot() - b0)   (textures \(2 * w * h * 4 / 1_048_576) MB)")
