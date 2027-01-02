// idle: milliseconds since the mouse last moved. Run the live tests only while nobody uses the Mac.
import CoreGraphics
print(Int(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved) * 1000))
