// Build with the old or new SystemPointer.swift and stubs.swift, and -sanitize=thread: do the live pointer sizes race, and does a big size come back?
import Foundation
let pointer = SystemPointer(), core = UniversalAccessCore.shared
// A slider dragged back and forth over 4x, presses in between.
for round in 0..<150 {
    try! pointer.setScale(6 + Double(round % 3)); pointer.showPressed(3); usleep(3_000); pointer.endPress()
    if round % 2 == 0 { _ = core.setCursorScale(4) }
    usleep(3_000); try! pointer.setScale(2)
}
// The size goes over 4x and straight back down; a pair picked after that must leave the small size alone.
var wrong = 0
for _ in 0..<60 {
    try! pointer.setScale(7); try! pointer.setScale(2); usleep(4_000)
    try! pointer.apply(.macOSLight); usleep(8_000)
    if abs(core.shownCursorScale()! - 2) > 0.01 { wrong += 1; try! pointer.setScale(2); usleep(3_000); try! pointer.setScale(2) }
}
print("size jumped back up after picking a pair:", wrong, "of 60")
CFPreferencesSetMultiple(nil, ["cursorOutline", "cursorFill", "mouseDriverCursorSize"] as CFArray, "pointer-colors-race-check" as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
CFPreferencesSynchronize("pointer-colors-race-check" as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
