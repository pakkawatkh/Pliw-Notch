import AppKit
import CoreGraphics
import PliwNotchCore

/// Strictly notch-sized interactive NSPanel (`0px` below the Menu Bar) that NEVER interferes
/// with browser tabs or app titlebars.
/// Hover visuals render subtle horizontal pitch-black Notch Wings expanding slightly left & right
/// of the hardware notch inside a click-through overlay (`ignoresMouseEvents = true`) — zero water droplet.
final class NotchTriggerWindow: NSPanel {
    private let hitView: NotchHitView
    private let visualOverlay: NotchHoverWingsOverlayWindow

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

    var showHoverGlow: Bool {
        get { visualOverlay.showHoverGlow }
        set { visualOverlay.showHoverGlow = newValue }
    }

    var isSuppressed: Bool {
        get { visualOverlay.isSuppressed }
        set { visualOverlay.isSuppressed = newValue }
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
        self.visualOverlay = NotchHoverWingsOverlayWindow(notchFrame: frame)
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

        self.hitView.onHoverChanged = { [weak self, weak visualOverlay] hovering in
            let panelOpen = self?.isPanelOpenProvider?() ?? false
            visualOverlay?.setHovered(hovering && !panelOpen)
        }
        self.hitView.onDragTargetedChanged = { [weak visualOverlay] targeted in
            visualOverlay?.setDragTargeted(targeted)
        }

        self.contentView = hitView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func orderFrontRegardless() {
        super.orderFrontRegardless()
        visualOverlay.orderFrontRegardless()
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        visualOverlay.orderOut(sender)
    }

    func updateGeometry(_ geometry: NotchGeometry) {
        let notchFrame = Self.hitFrame(for: geometry.notchRect)
        setFrame(notchFrame, display: true)
        hitView.frame = CGRect(origin: .zero, size: notchFrame.size)
        visualOverlay.updateNotchFrame(geometry.notchRect)
    }
}

private final class NotchHitView: NSView {
    var onClick: (() -> Void)?
    var onDragEntered: (() -> Void)?
    var onDragExited: (() -> Void)?
    var onPasteboardDropped: ((NSPasteboard) -> Bool)?
    var isPanelOpenProvider: (() -> Bool)?
    var onHoverChanged: ((Bool) -> Void)?
    var onDragTargetedChanged: ((Bool) -> Void)?

    private var trackingAreaRef: NSTrackingArea?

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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        onHoverChanged?(false)
        onClick?()
    }

    // MARK: - NSDraggingDestination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDragTargetedChanged?(true)
        onDragEntered?()
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragTargetedChanged?(false)
        onDragExited?()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragTargetedChanged?(false)
        return onPasteboardDropped?(sender.draggingPasteboard) ?? false
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        onDragTargetedChanged?(false)
    }
}

/// 100% click-through overlay (`ignoresMouseEvents = true`) strictly within the notch row height
/// (`0px` below the Menu Bar) that expands subtle pitch-black wings left & right on hover.
private final class NotchHoverWingsOverlayWindow: NSPanel {
    private let wingsView: NotchHoverWingsCanvasView
    private let padX: CGFloat = 28

    var showHoverGlow: Bool {
        get { wingsView.showHoverGlow }
        set { wingsView.showHoverGlow = newValue }
    }

    var isSuppressed: Bool {
        get { wingsView.isSuppressed }
        set { wingsView.isSuppressed = newValue }
    }

    init(notchFrame: CGRect) {
        let overlayFrame = CGRect(
            x: notchFrame.minX - 28,
            y: notchFrame.minY,
            width: notchFrame.width + 56,
            height: notchFrame.height
        )
        self.wingsView = NotchHoverWingsCanvasView(
            frame: CGRect(origin: .zero, size: overlayFrame.size),
            padX: 28
        )
        super.init(
            contentRect: overlayFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 1)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = true
        self.hidesOnDeactivate = false
        self.isMovable = false
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]

        self.contentView = wingsView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func updateNotchFrame(_ notchFrame: CGRect) {
        let overlayFrame = CGRect(
            x: notchFrame.minX - padX,
            y: notchFrame.minY,
            width: notchFrame.width + padX * 2,
            height: notchFrame.height
        )
        setFrame(overlayFrame, display: true)
        wingsView.frame = CGRect(origin: .zero, size: overlayFrame.size)
        wingsView.needsDisplay = true
    }

    func setHovered(_ hovered: Bool) {
        wingsView.setHovered(hovered)
    }

    func setDragTargeted(_ targeted: Bool) {
        wingsView.setDragTargeted(targeted)
    }
}

private final class NotchHoverWingsCanvasView: NSView {
    let padX: CGFloat
    var showHoverGlow: Bool = true { didSet { needsDisplay = true } }
    var isSuppressed: Bool = false {
        didSet {
            if isSuppressed {
                targetHoverProgress = 0.0
                startTimerIfNeeded()
            }
            needsDisplay = true
        }
    }

    private var hoverProgress: CGFloat = 0.0
    private var targetHoverProgress: CGFloat = 0.0
    private var hoverVelocity: CGFloat = 0.0
    private var isDragTargeted: Bool = false
    private var animTimer: Timer?

    init(frame frameRect: NSRect, padX: CGFloat) {
        self.padX = padX
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        animTimer?.invalidate()
    }

    func setHovered(_ hovered: Bool) {
        targetHoverProgress = (hovered && !isSuppressed) ? 1.0 : 0.0
        startTimerIfNeeded()
    }

    func setDragTargeted(_ targeted: Bool) {
        isDragTargeted = targeted
        needsDisplay = true
    }

    private func startTimerIfNeeded() {
        guard animTimer == nil else { return }
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }

            let force = (self.targetHoverProgress - self.hoverProgress) * 0.24
            self.hoverVelocity = (self.hoverVelocity + force) * 0.66
            self.hoverProgress += self.hoverVelocity

            let stillAnimating = abs(self.targetHoverProgress - self.hoverProgress) > 0.004
                || abs(self.hoverVelocity) > 0.004
            if !stillAnimating {
                self.hoverProgress = self.targetHoverProgress
                self.hoverVelocity = 0
            }

            self.needsDisplay = true

            if !stillAnimating {
                timer.invalidate()
                self.animTimer = nil
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        guard !isDragTargeted, !isSuppressed, showHoverGlow else { return }

        let p = max(0.0, min(1.15, hoverProgress))
        guard p > 0.01 else { return }

        let wingSpread: CGFloat = 15.0 * p
        let topY = bounds.maxY
        let bottomY: CGFloat = 0.5
        let bodyLeft = padX - wingSpread
        let bodyRight = bounds.width - padX + wingSpread
        guard bodyRight > bodyLeft + 20 else { return }

        let earR = min(6.0, wingSpread * 0.45)
        let cornerR = min(10.0, (topY - bottomY) * 0.34)
        let alpha = min(1.0, p * 1.2)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: bodyLeft - earR, y: topY))
        if earR > 0.4 {
            path.addQuadCurve(
                to: CGPoint(x: bodyLeft, y: topY - earR),
                control: CGPoint(x: bodyLeft, y: topY)
            )
        } else {
            path.addLine(to: CGPoint(x: bodyLeft, y: topY))
        }
        path.addLine(to: CGPoint(x: bodyLeft, y: bottomY + cornerR))
        path.addQuadCurve(
            to: CGPoint(x: bodyLeft + cornerR, y: bottomY),
            control: CGPoint(x: bodyLeft, y: bottomY)
        )
        path.addLine(to: CGPoint(x: bodyRight - cornerR, y: bottomY))
        path.addQuadCurve(
            to: CGPoint(x: bodyRight, y: bottomY + cornerR),
            control: CGPoint(x: bodyRight, y: bottomY)
        )
        path.addLine(to: CGPoint(x: bodyRight, y: topY - earR))
        if earR > 0.4 {
            path.addQuadCurve(
                to: CGPoint(x: bodyRight + earR, y: topY),
                control: CGPoint(x: bodyRight, y: topY)
            )
        } else {
            path.addLine(to: CGPoint(x: bodyRight, y: topY))
        }
        path.closeSubpath()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: alpha))
        ctx.fillPath()
        ctx.restoreGState()

        // Subtle outer specular edge along the side wings
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.14 * min(1.0, p)))
        ctx.setLineWidth(1.0)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
