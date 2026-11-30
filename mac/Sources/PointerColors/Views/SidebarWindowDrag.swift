import AppKit
import SwiftUI

/// Lets the sidebar's empty space move the window, as the title bar does: below the pages, between
/// them, and around the search field. Pages, headings and the field keep their clicks.
struct SidebarWindowDrag: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView {
        DragView()
    }

    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView {
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            // The list takes clicks on its empty space, so they're caught before it gets them.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                // Local monitors run on the main thread, with the event the window is about to get.
                nonisolated(unsafe) let event = event
                let used = MainActor.assumeIsolated { self?.dragsWindow(event) ?? false }
                return used ? nil : event
            }
        }

        override func removeFromSuperview() {
            removeMonitor()
            super.removeFromSuperview()
        }

        private func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// Moves the window when the press lands on the sidebar's empty space.
        private func dragsWindow(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil,
                  isEmptySpace(at: event.locationInWindow) else { return false }
            window.performDrag(with: event)
            return true
        }

        private func isEmptySpace(at point: NSPoint) -> Bool {
            guard convert(bounds, to: nil).contains(point),
                  let content = window?.contentView,
                  let hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point) else { return false }
            if hit === self { return true }
            guard let list = Self.table(containing: hit) else { return false }
            return list.row(at: list.convert(point, from: nil)) < 0
        }

        /// The list the view belongs to: the view itself, one of its ancestors, or the list its
        /// scroll view shows.
        private static func table(containing view: NSView) -> NSTableView? {
            var current: NSView? = view
            while let candidate = current {
                if let table = candidate as? NSTableView { return table }
                if let table = (candidate as? NSScrollView)?.documentView as? NSTableView { return table }
                if let table = (candidate as? NSClipView)?.documentView as? NSTableView { return table }
                current = candidate.superview
            }
            return nil
        }
    }
}
