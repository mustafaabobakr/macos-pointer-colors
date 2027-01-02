// diff a.bgra b.bgra out.png: how two raw pictures differ, and a close-up of the worst spot: old, new, difference x6.
import AppKit
let v = CommandLine.arguments, a = [UInt8](try! Data(contentsOf: URL(filePath: v[1]))), b = [UInt8](try! Data(contentsOf: URL(filePath: v[2])))
let size = v[1].split(separator: "-").last!.split(separator: ".")[0].split(separator: "x").map { Int($0)! }, w = size[0], h = size[1]
var counts = [0, 0, 0, 0], sum = 0, most = 0, spot = 0
for i in 0..<(w * h) {
    var m = 0
    for c in 0..<3 { let d = Int(b[i*4+c]) - Int(a[i*4+c]); m = max(m, abs(d)); sum += d }
    if m > 0 { counts[0] += 1 }; if m > 8 { counts[1] += 1 }; if m > 16 { counts[2] += 1 }; if m > 32 { counts[3] += 1 }
    if m > most { (most, spot) = (m, i) }
}
print("differ \(counts[0]) >8 \(counts[1]) >16 \(counts[2]) >32 \(counts[3]) max \(most) mean signed \(Double(sum) / Double(max(counts[0], 1)) / 3) at \(spot % w),\(spot / w)")
guard v.count > 3 else { exit(0) }
let r = 60, z = 8, cx = min(max(spot % w, r), w - r - 1), cy = min(max(spot / w, r), h - r - 1)
var out = [UInt8](repeating: 255, count: 3 * 2 * r * z * 2 * r * z * 4)
let row = 3 * 2 * r * z
for y in 0..<(2 * r * z) { for x in 0..<row {
    let pane = x / (2 * r * z), px = cx - r + (x % (2 * r * z)) / z, py = cy - r + y / z, i = (py * w + px) * 4, o = (y * row + x) * 4
    for c in 0..<3 { out[o + 2 - c] = pane == 0 ? a[i+c] : pane == 1 ? b[i+c] : UInt8(min(abs(Int(a[i+c]) - Int(b[i+c])) * 6, 255)) }
} }
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: row, pixelsHigh: 2 * r * z, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: row * 4, bitsPerPixel: 32)!
memcpy(rep.bitmapData!, out, out.count)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: v[3]))
