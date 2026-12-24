import AppKit
import CoreGraphics
import PliwNotchCore

/// Strictly notch-sized invisible interactive NSPanel (`0px` below the Menu Bar) that NEVER
/// renders hover visuals or interferes with browser tabs, app titlebars, or the hardware notch.
/// Handles click-to-toggle and drop-onto-notch delegation only.
final class NotchTriggerWindow: NSPanel {
    private let hitView: NotchHitView

    var onNotchClicked: (() -> Void)? {
        get { hitView.onClick }
        set { hitView.onClick = newValue }
    }

    var onDragEnteredNotch: (() -> Void)? {
        get { hitView.onDragEntered }
        set { hitView.onDragEntered = newValue }
    }

    var onDragExitedNotch: (() -> Void)? {
        get { hitView.onDragExited }
        set { hitView.onDragExited = newValue }
    }

    var onPasteboardDropped: ((NSPasteboard) -> Bool)? {
        get { hitView.onPasteboardDropped }
        set { hitView.onPasteboardDropped = newValue }
    }

    var isPanelOpenProvider: (() -> Bool)? {
        get { hitView.isPanelOpenProvider }
        set { hitView.isPanelOpenProvider = newValue }
    }

    static func hitFrame(for notchRect: CGRect) -> CGRect {
        CGRect(
            x: notchRect.minX,
            y: notchRect.minY,
            width: notchRect.width,
            height: notchRect.height + 4
        )
    }

    init(frame: CGRect) {
        let hitRect = Self.hitFrame(for: frame)
        self.hitView = NotchHitView(frame: CGRect(origin: .zero, size: hitRect.size))
        super.init(
            contentRect: hitRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 1)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.hidesOnDeactivate = false
        self.isMovable = false
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]

        self.contentView = hitView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func updateGeometry(_ geometry: NotchGeometry) {
        let notchFrame = Self.hitFrame(for: geometry.notchRect)
        setFrame(notchFrame, display: true)
        hitView.frame = CGRect(origin: .zero, size: notchFrame.size)
    }
}

private final class NotchHitView: NSView {
    var onClick: (() -> Void)?
    var onDragEntered: (() -> Void)?
    var onDragExited: (() -> Void)?
    var onPasteboardDropped: ((NSPasteboard) -> Bool)?
    var isPanelOpenProvider: (() -> Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Near-invisible 0.5% black fill strictly inside the hardware notch so macOS CoreDrag
        // and WindowServer hit-testing never treat the window as 100% transparent click-through.
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.005).cgColor
        var types: [NSPasteboard.PasteboardType] = [
            .fileURL, .URL, .png, .tiff, .string,
            NSPasteboard.PasteboardType("NSFilenamesPboardType"),
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.image")
        ]
        types.append(contentsOf: NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        registerForDraggedTypes(types)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    // MARK: - NSDraggingDestination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDragEntered?()
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragExited?()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onPasteboardDropped?(sender.draggingPasteboard) ?? false
    }
}
