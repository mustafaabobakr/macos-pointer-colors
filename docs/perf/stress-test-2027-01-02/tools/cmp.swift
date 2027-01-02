// Compares raw pixel files of the same name in two folders.
import Foundation
let a = URL(filePath: CommandLine.arguments[1]), b = URL(filePath: CommandLine.arguments[2])
for name in try FileManager.default.contentsOfDirectory(atPath: a.path).sorted() where name.hasSuffix(".bgra") {
    guard let x = try? Data(contentsOf: a.appending(path: name)), let y = try? Data(contentsOf: b.appending(path: name)), x.count == y.count else { print(name, "missing"); continue }
    var differ = 0, most = 0, drawn = 0
    x.withUnsafeBytes { p in y.withUnsafeBytes { q in
        let first = (p[0], p[1], p[2])
        for i in stride(from: 0, to: p.count, by: 4) {
            if p[i] != first.0 || p[i+1] != first.1 || p[i+2] != first.2 { drawn += 1 }
            var d = 0
            for c in 0..<3 { d = max(d, abs(Int(p[i+c]) - Int(q[i+c]))) }
            if d > 0 { differ += 1; most = max(most, d) }
        }
    } }
    print(name.replacingOccurrences(of: ".bgra", with: ""), "drawn", drawn, "differ", differ, "max", most)
}
