// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import SwiftUI

/// One thing to drag out of the notch: what the other app receives, and what follows the pointer.
struct DragPayload {
    let writer: any NSPasteboardWriting
    let picture: NSImage

    /// A web address, as a link where links are taken and as its text in any text field.
    static func link(_ address: String) -> DragPayload {
        let item = NSPasteboardItem()
        item.setString(address, forType: .URL)
        item.setString(address, forType: .string)
        return DragPayload(writer: item, picture: label(address))
    }

    static func text(_ text: String) -> DragPayload {
        DragPayload(writer: text as NSString, picture: label(text))
    }

    /// The file itself, as Finder drags it.
    @MainActor static func file(_ url: URL) -> DragPayload {
        let picture = FilePreview.thumbnail(url.path, pixels: 160) ?? NSWorkspace.shared.icon(forFile: url.path)
        return DragPayload(writer: url as NSURL, picture: picture)
    }

    /// A small tag with the text's first line.
    private static func label(_ text: String) -> NSImage {
        let line = String(text.split(whereSeparator: \.isNewline).first.map(String.init)?.prefix(48) ?? "")
        let string = NSAttributedString(
            string: line, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white])
        let size = NSSize(width: ceil(string.size().width) + 20, height: 26)
        return NSImage(size: size, flipped: false) { rect in
            NSColor(white: 0.12, alpha: 0.92).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
            string.draw(at: NSPoint(x: 10, y: (rect.height - string.size().height) / 2))
            return true
        }
    }
}

extension View {
    /// A click does `click`; a drag takes `payloads` to another app, copying, never moving. SwiftUI's
    /// `onDrag` doesn't start on a button and carries one item, so AppKit does both here. The view
    /// gives under the pointer as the shelf's rows do.
    func dragOut(help: String, payloads: @escaping () -> [DragPayload], click: @escaping () -> Void) -> some View {
        modifier(DragOut(help: help, payloads: payloads, click: click))
    }
}

private struct DragOut: ViewModifier {
    let help: String
    let payloads: () -> [DragPayload]
    let click: () -> Void

    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.13), value: pressed)
            .overlay { Surface(help: help, payloads: payloads, click: click, press: { pressed = $0 }) }
    }
}

private struct Surface: NSViewRepresentable {
    let help: String
    let payloads: () -> [DragPayload]
    let click: () -> Void
    let press: (Bool) -> Void

    func makeNSView(context: Context) -> DragSourceView { DragSourceView() }

    func updateNSView(_ view: DragSourceView, context: Context) {
        view.toolTip = help
        view.payloads = payloads
        view.click = click
        view.press = press
    }
}

final class DragSourceView: NSView, NSDraggingSource {
    var payloads: () -> [DragPayload] = { [] }
    var click: () -> Void = {}
    var press: (Bool) -> Void = { _ in }
    private var down: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Right and Control clicks go through to the SwiftUI view, for its menu.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let event = NSApp.currentEvent,
            event.type == .rightMouseDown || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
        {
            return nil
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        down = event
        press(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down,
            hypot(event.locationInWindow.x - down.locationInWindow.x, event.locationInWindow.y - down.locationInWindow.y) > 4
        else { return }
        let carried = payloads()
        guard !carried.isEmpty else { return }
        self.down = nil
        press(false)
        let start = convert(down.locationInWindow, from: nil)
        let items = carried.enumerated().map { index, payload in
            let item = NSDraggingItem(pasteboardWriter: payload.writer)
            let size = payload.picture.size
            let scale = min(1, 220 / max(size.width, 1), 64 / max(size.height, 1))
            let shown = NSSize(width: size.width * scale, height: size.height * scale)
            let offset = CGFloat(min(index, 3)) * 5
            item.setDraggingFrame(
                NSRect(
                    x: start.x - shown.width / 2 + offset, y: start.y - shown.height / 2 - offset,
                    width: shown.width, height: shown.height),
                contents: payload.picture)
            return item
        }
        OutgoingDrag.isActive = true
        beginDraggingSession(with: items, event: down, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        press(false)
        guard down != nil else { return }
        down = nil
        if bounds.contains(convert(event.locationInWindow, from: nil)) { click() }
    }

    /// Only ever a copy: dragging a file to a folder on the same disk must not move it off the shelf.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        OutgoingDrag.isActive = false
    }
}
