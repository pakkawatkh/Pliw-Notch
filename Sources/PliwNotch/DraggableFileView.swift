import AppKit
import PliwNotchCore
import SwiftUI

/// Native AppKit `NSDraggingSource` overlay for a file/folder row or grid tile.
/// Guarantees reliable drag-and-drop into Chrome, Safari, Slack, Line, Figma, Finder,
/// Premiere, Mail, etc., even from a non-activating floating NSPanel.
struct DraggableFileOverlay: NSViewRepresentable {
    let item: FileItem
    let isSelected: Bool
    let dragURLsProvider: () -> [URL]
    let dragIconProvider: () -> NSImage
    let onSelect: (_ additive: Bool, _ range: Bool) -> Void
    let onDoubleClick: () -> Void
    let onDragStateChanged: (Bool) -> Void
    let onDraggedToTrash: ([URL]) -> Void
    let onDragCompleted: () -> Void
    let contextMenuBuilder: () -> NSMenu

    func makeNSView(context: Context) -> DraggableFileNSView {
        let view = DraggableFileNSView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: DraggableFileNSView, context: Context) {
        nsView.item = item
        nsView.isItemSelected = isSelected
        nsView.dragURLsProvider = dragURLsProvider
        nsView.dragIconProvider = dragIconProvider
        nsView.onSelect = onSelect
        nsView.onDoubleClick = onDoubleClick
        nsView.onDragStateChanged = onDragStateChanged
        nsView.onDraggedToTrash = onDraggedToTrash
        nsView.onDragCompleted = onDragCompleted
        nsView.contextMenuBuilder = contextMenuBuilder
    }
}

final class DraggableFileNSView: NSView, NSDraggingSource {
    var item: FileItem?
    var isItemSelected: Bool = false
    var dragURLsProvider: (() -> [URL])?
    var dragIconProvider: (() -> NSImage)?
    var onSelect: ((Bool, Bool) -> Void)?
    var onDoubleClick: (() -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?
    var onDraggedToTrash: (([URL]) -> Void)?
    var onDragCompleted: (() -> Void)?
    var contextMenuBuilder: (() -> NSMenu)?

    private var mouseDownPoint: CGPoint?
    private var didStartDrag = false
    private var deferredSingleSelect = false
    private var activeDragURLs: [URL] = []

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
        deferredSingleSelect = false

        let additive = event.modifierFlags.contains(.command)
        let range = event.modifierFlags.contains(.shift)

        if !additive && !range && isItemSelected {
            // Preserve multi-selection on mouseDown so dragging a selected group drags ALL of them;
            // collapse to single selection on mouseUp only if no drag started.
            deferredSingleSelect = true
        } else {
            onSelect?(additive, range)
        }

        if event.clickCount == 2 {
            deferredSingleSelect = false
            onDoubleClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 4 else { return }

        let urls = dragURLsProvider?() ?? (item.map { [$0.url] } ?? [])
        guard !urls.isEmpty else { return }

        didStartDrag = true
        deferredSingleSelect = false
        activeDragURLs = urls
        onDragStateChanged?(true)

        let rawIcon = dragIconProvider?() ?? NSWorkspace.shared.icon(forFile: urls[0].path)
        let icon = (rawIcon.copy() as? NSImage) ?? rawIcon
        let previewSize = CGSize(width: 48, height: 48)
        icon.size = previewSize

        let dragItems: [NSDraggingItem] = urls.enumerated().map { idx, url in
            let draggingItem = NSDraggingItem(pasteboardWriter: url as NSURL)
            let frame = NSRect(
                x: current.x - previewSize.width / 2 + CGFloat(min(idx, 5) * 4),
                y: current.y - previewSize.height / 2 - CGFloat(min(idx, 5) * 4),
                width: previewSize.width,
                height: previewSize.height
            )
            let rawItemIcon = idx == 0 ? icon : NSWorkspace.shared.icon(forFile: url.path)
            let itemIcon = (rawItemIcon.copy() as? NSImage) ?? rawItemIcon
            itemIcon.size = previewSize
            draggingItem.setDraggingFrame(frame, contents: itemIcon)
            return draggingItem
        }

        beginDraggingSession(with: [dragItems].flatMap { $0 }, event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if deferredSingleSelect && !didStartDrag {
            onSelect?(false, false)
        }
        mouseDownPoint = nil
        didStartDrag = false
        deferredSingleSelect = false
    }

    override func rightMouseDown(with event: NSEvent) {
        if !isItemSelected {
            onSelect?(false, false)
        }
        if let menu = contextMenuBuilder?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    // MARK: - NSDraggingSource

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            // Include `.delete` so macOS Dock Trash accepts dropped files and notifies us via `operation == .delete`.
            return [.copy, .move, .link, .generic, .delete]
        case .withinApplication:
            return [.copy, .move]
        @unknown default:
            return .copy
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        let urls = activeDragURLs
        activeDragURLs = []
        mouseDownPoint = nil
        didStartDrag = false
        deferredSingleSelect = false
        onDragStateChanged?(false)

        if operation == .delete && !urls.isEmpty {
            onDraggedToTrash?(urls)
        } else if operation != [] {
            // Refresh shortly after external move/trash so moved or trashed files disappear immediately
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.onDragCompleted?()
            }
        }
    }
}
