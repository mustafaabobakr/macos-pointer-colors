// Reads another process's CPU, energy, wakeups and memory once a second, with how many mouse
// moves, drags, clicks, scrolls and keys macOS counted meanwhile. Posts nothing.
import CoreGraphics
import Foundation
let pid = pid_t(CommandLine.arguments[1])!, seconds = Int(CommandLine.arguments[2])!
var tb = mach_timebase_info(); mach_timebase_info(&tb)
struct S { var cpu = 0.0, instr = 0.0, energy = 0.0, wake = 0.0, intr = 0.0, foot = 0.0, peak = 0.0 }
func read() -> S {
    var i = rusage_info_v6()
    let r = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) } }
    guard r == 0 else { print("rusage failed \(errno)"); exit(1) }
    return S(cpu: Double(i.ri_user_time + i.ri_system_time) * Double(tb.numer) / Double(tb.denom) / 1e6, instr: Double(i.ri_instructions),
             energy: Double(i.ri_energy_nj), wake: Double(i.ri_pkg_idle_wkups), intr: Double(i.ri_interrupt_wkups),
             foot: Double(i.ri_phys_footprint) / 1048576, peak: Double(i.ri_lifetime_max_phys_footprint) / 1048576)
}
func count(_ t: CGEventType) -> Int { Int(CGEventSource.counterForEventType(.combinedSessionState, eventType: t)) }
func events() -> [Int] { [count(.mouseMoved), count(.leftMouseDragged), count(.leftMouseDown), count(.scrollWheel), count(.keyDown)] }
print("sec\tmoves\tdrags\tclicks\tscrolls\tkeys\tcpu_ms\tMinstr\tenergy_mJ\tidlewake\tintrwake\tfoot_MB\tpeak_MB")
var a = read(), e = events()
for s in 1...seconds {
    Thread.sleep(forTimeInterval: 1)
    let b = read(), f = events(); let d = zip(f, e).map { $0 - $1 }
    print("\(s)\t" + d.map(String.init).joined(separator: "\t") + String(format: "\t%.2f\t%.2f\t%.3f\t%.0f\t%.0f\t%.1f\t%.0f", b.cpu - a.cpu, (b.instr - a.instr) / 1e6, (b.energy - a.energy) / 1e6, b.wake - a.wake, b.intr - a.intr, b.foot, b.peak))
    fflush(stdout); a = b; e = f
}
