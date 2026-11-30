// The AppKit layer over each list row. SwiftUI on macOS 13 can't tell a shift-click
// from a click or drag several things at once, so this view takes the row's clicks,
// drags, hover and right-click menu, and leaves the hover tool buttons to SwiftUI.

import AppKit
import SwiftUI

/// What a click with modifier keys does to the list selection, Finder style.
enum Selection {
    enum Action: Equatable { case open, changed }

    /// - shift-click: select everything from the anchor to this row
    /// - ⌘-click (or shift-click with no anchor): add or remove this row
    /// - plain click with a selection: clear it
    /// - plain click with none: open the row
    static func click(_ name: String, shift: Bool, command: Bool, in list: [String],
                      selection: inout Set<String>, anchor: inout String?) -> Action {
        if shift, let a = anchor, let i = list.firstIndex(of: a), let j = list.firstIndex(of: name) {
            selection = Set(list[min(i, j)...max(i, j)])
            return .changed
        }
        if shift || command {
            if selection.contains(name) { selection.remove(name) } else { selection.insert(name) }
            anchor = name
            return .changed
        }
        if !selection.isEmpty {
            selection = []
            anchor = nil
            return .changed
        }
        return .open
    }
}

struct RowSurface: NSViewRepresentable {
    /// Width at the trailing edge whose clicks go through to SwiftUI (the hover tools).
    var passThroughTrailing: CGFloat
    var toolTip: String
    var onHover: (Bool) -> Void
    var onClick: (NSEvent.ModifierFlags) -> Void
    /// What a drag starting on this row carries: each clip's pasteboard URL and picture.
    var dragItems: () -> [(url: URL, image: NSImage)]
    var menu: () -> NSMenu

    func makeNSView(context: Context) -> RowSurfaceView { RowSurfaceView() }

    func updateNSView(_ v: RowSurfaceView, context: Context) {
        v.passThroughTrailing = passThroughTrailing
        v.toolTip = toolTip.isEmpty ? nil : toolTip
        v.onHover = onHover
        v.onClick = onClick
        v.dragItems = dragItems
        v.makeMenu = menu
    }
}

final class RowSurfaceView: NSView, NSDraggingSource {
    var passThroughTrailing: CGFloat = 0
    var onHover: ((Bool) -> Void)?
    var onClick: ((NSEvent.ModifierFlags) -> Void)?
    var dragItems: (() -> [(url: URL, image: NSImage)])?
    var makeMenu: (() -> NSMenu)?

    private var downEvent: NSEvent?
    private var dragging = false
    private var tracking: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard bounds.contains(p) else { return nil }
        if passThroughTrailing > 0, p.x > bounds.maxX - passThroughTrailing { return nil }
        return self
    }

    // MARK: hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    // MARK: click and drag

    override func mouseDown(with event: NSEvent) {
        downEvent = event
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragging, let down = downEvent else { return }
        let a = down.locationInWindow, b = event.locationInWindow
        guard hypot(b.x - a.x, b.y - a.y) > 4 else { return }
        dragging = true
        startDrag(event)
    }

    override func mouseUp(with event: NSEvent) {
        if let down = downEvent, !dragging { onClick?(down.modifierFlags) }
        downEvent = nil
        dragging = false
    }

    override func menu(for event: NSEvent) -> NSMenu? { makeMenu?() }

    private func startDrag(_ event: NSEvent) {
        let things = dragItems?() ?? []
        guard !things.isEmpty else { return }
        let at = convert(event.locationInWindow, from: nil)
        let side: CGFloat = 40
        let items: [NSDraggingItem] = things.enumerated().map { i, thing in
            let item = NSDraggingItem(pasteboardWriter: thing.url as NSURL)
            let step = CGFloat(min(i, 5)) * 6
            item.setDraggingFrame(NSRect(x: at.x - side / 2 + step, y: at.y - side / 2 - step,
                                         width: side, height: side),
                                  contents: thing.image)
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Dropping back onto Clips itself would send the clips again.
        context == .outsideApplication ? .copy : []
    }
}

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func run() { handler() }
}
