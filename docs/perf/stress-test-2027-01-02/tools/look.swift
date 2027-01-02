// look <base.bgra> <after.bgra> <w> <h> <out.png>: how big differences are, and a picture of the worst spot: before, after, difference ×4.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
let args = CommandLine.arguments, w = Int(args[3])!, h = Int(args[4])!
let x = [UInt8](try Data(contentsOf: URL(filePath: args[1]))), y = [UInt8](try Data(contentsOf: URL(filePath: args[2])))
var bins = [0, 0, 0, 0, 0], worst = (0, 0, 0), cells = [Int: Int]()
for i in 0..<(w * h) {
    var d = 0
    for c in 0..<3 { d = max(d, abs(Int(x[i*4+c]) - Int(y[i*4+c]))) }
    if d == 0 { continue }
    bins[d <= 2 ? 0 : d <= 8 ? 1 : d <= 16 ? 2 : d <= 32 ? 3 : 4] += 1
    if d > 16 { cells[(i / w / 60) * 1000 + (i % w) / 60, default: 0] += 1 }
}
print("differ by 1-2:", bins[0], " 3-8:", bins[1], " 9-16:", bins[2], " 17-32:", bins[3], " over 32:", bins[4])
let cell = cells.max { $0.value < $1.value }?.key ?? 0, side = 150, zoom = 4
let ox = min(max(cell % 1000 * 60 - 45, 0), w - side), oy = min(max(cell / 1000 * 60 - 45, 0), h - side)
let W = side * zoom * 3 + 40, H = side * zoom
var out = [UInt8](repeating: 255, count: W * H * 4)
for p in 0..<3 { for v in 0..<H { for u in 0..<(side * zoom) {
    let s = ((oy + v / zoom) * w + ox + u / zoom) * 4, t = (v * W + p * (side * zoom + 20) + u) * 4
    for c in 0..<3 { out[t+c] = p == 0 ? x[s+c] : p == 1 ? y[s+c] : UInt8(min(abs(Int(x[s+c]) - Int(y[s+c])) * 4, 255)) }
} } }
let provider = CGDataProvider(data: Data(out) as CFData)!
let image = CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
let d = CGImageDestinationCreateWithURL(URL(filePath: args[5]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(d, image, nil); CGImageDestinationFinalize(d)
