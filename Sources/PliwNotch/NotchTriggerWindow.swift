import AppKit
import CoreGraphics
import PliwNotchCore

/// Strictly notch-sized interactive NSPanel (`extraBottom == 0`) that NEVER extends below
/// the Menu Bar — guaranteeing 0% click interference with browser tabs or app titlebars!
/// Visuals (hanging water droplet, drip fall, docked liquid bridge) are rendered in a
/// separate click-through `NotchDropletOverlayWindow` (`ignoresMouseEvents = true`).
final class NotchTriggerWindow: NSPanel {
    private let hitView: NotchHitView
    private let visualOverlay: NotchDropletOverlayWindow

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

    var isPanelDocked: Bool {
        get { visualOverlay.isPanelDocked }
        set { visualOverlay.isPanelDocked = newValue }
    }

    var showHoverGlow: Bool {
        get { visualOverlay.showHoverGlow }
        set { visualOverlay.showHoverGlow = newValue }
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
        self.visualOverlay = NotchDropletOverlayWindow(notchFrame: frame)
        super.init(
            contentRect: hitRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        // High window level strictly inside the hardware notch rect so slamming the mouse
        // all the way to the very top edge of the screen inside the notch ALWAYS registers clicks!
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

        self.hitView.onHoverChanged = { [weak visualOverlay] hovering in
            visualOverlay?.setHovered(hovering)
        }
        self.hitView.onDragTargetedChanged = { [weak visualOverlay] targeted in
            visualOverlay?.setDragTargeted(targeted)
        }
        self.hitView.onTriggerDrip = { [weak visualOverlay] in
            visualOverlay?.triggerDrip()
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
        // Trigger window is STRICTLY inside the notch rect (0px below Menu Bar!),
        // extended +4pt at the very top edge so the highest pixel inside the notch is always clickable.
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
    var onTriggerDrip: (() -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Near-invisible 0.5% black fill strictly inside the black hardware notch so macOS CoreDrag
        // and WindowServer hit-testing NEVER treat the window as 100% transparent click-through.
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
        // Immediately morph the hanging droplet directly into the floating window (no separate falling drop)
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

/// 100% click-through visual overlay window (`ignoresMouseEvents = true`) that renders
/// the translucent Liquid Glass water droplet on hover, drip fall on click, and docked
/// meniscus bridge — NEVER blocking clicks to browser tabs or any window underneath!
private final class NotchDropletOverlayWindow: NSPanel {
    private let dropletView: NotchDropletCanvasView
    private let padX: CGFloat = 24
    private let extraBottom: CGFloat = 38

    var showHoverGlow: Bool {
        get { dropletView.showHoverGlow }
        set { dropletView.showHoverGlow = newValue }
    }

    var isPanelDocked: Bool {
        get { dropletView.isPanelDocked }
        set { dropletView.isPanelDocked = newValue }
    }

    init(notchFrame: CGRect) {
        let overlayFrame = CGRect(
            x: notchFrame.minX - 24,
            y: notchFrame.minY - 38,
            width: notchFrame.width + 48,
            height: notchFrame.height + 38
        )
        self.dropletView = NotchDropletCanvasView(
            frame: CGRect(origin: .zero, size: overlayFrame.size),
            extraBottom: 38
        )
        super.init(
            contentRect: overlayFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        // High window level strictly inside the hardware notch rect so slamming the mouse
        // all the way to the very top edge of the screen inside the notch ALWAYS registers clicks!
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 1)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        // CRITICAL: Always click-through at Window Server level so browser tabs below are NEVER blocked!
        self.ignoresMouseEvents = true
        self.hidesOnDeactivate = false
        self.isMovable = false
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]

        self.contentView = dropletView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func updateNotchFrame(_ notchFrame: CGRect) {
        let overlayFrame = CGRect(
            x: notchFrame.minX - padX,
            y: notchFrame.minY - extraBottom,
            width: notchFrame.width + padX * 2,
            height: notchFrame.height + extraBottom
        )
        setFrame(overlayFrame, display: true)
        dropletView.frame = CGRect(origin: .zero, size: overlayFrame.size)
        dropletView.needsDisplay = true
    }

    func setHovered(_ hovered: Bool) {
        dropletView.setHovered(hovered)
    }

    func setDragTargeted(_ targeted: Bool) {
        dropletView.setDragTargeted(targeted)
    }

    func triggerDrip() {
        dropletView.triggerDrip()
    }
}

private final class NotchDropletCanvasView: NSView {
    let extraBottom: CGFloat
    var showHoverGlow: Bool = true { didSet { needsDisplay = true } }
    var isPanelDocked: Bool = false {
        didSet {
            if oldValue != isPanelDocked {
                targetBridgeProgress = isPanelDocked ? 1.0 : 0.0
                startTimerIfNeeded()
            }
        }
    }

    private var hoverProgress: CGFloat = 0.0
    private var targetHoverProgress: CGFloat = 0.0
    private var hoverVelocity: CGFloat = 0.0

    private var dripProgress: CGFloat = 0.0
    private var isDripping: Bool = false

    private var bridgeProgress: CGFloat = 0.0
    private var targetBridgeProgress: CGFloat = 0.0

    private var isDragTargeted: Bool = false
    private var animTimer: Timer?

    init(frame frameRect: NSRect, extraBottom: CGFloat) {
        self.extraBottom = extraBottom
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
        targetHoverProgress = hovered ? 1.0 : 0.0
        startTimerIfNeeded()
    }

    func setDragTargeted(_ targeted: Bool) {
        isDragTargeted = targeted
        needsDisplay = true
    }

    func triggerDrip() {
        isDripping = true
        dripProgress = 0.0
        hoverProgress = max(hoverProgress, 0.85)
        startTimerIfNeeded()
    }

    private func startTimerIfNeeded() {
        guard animTimer == nil else { return }
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }

            var stillAnimating = false

            let force = (self.targetHoverProgress - self.hoverProgress) * 0.22
            self.hoverVelocity = (self.hoverVelocity + force) * 0.68
            self.hoverProgress += self.hoverVelocity

            if abs(self.targetHoverProgress - self.hoverProgress) > 0.004 || abs(self.hoverVelocity) > 0.004 {
                stillAnimating = true
            } else {
                self.hoverProgress = self.targetHoverProgress
                self.hoverVelocity = 0
            }

            let bridgeDiff = self.targetBridgeProgress - self.bridgeProgress
            if abs(bridgeDiff) > 0.01 {
                self.bridgeProgress += bridgeDiff * 0.28
                stillAnimating = true
            } else {
                self.bridgeProgress = self.targetBridgeProgress
            }

            if self.isDripping {
                self.dripProgress += 0.095
                if self.dripProgress >= 1.0 {
                    self.isDripping = false
                    self.dripProgress = 0.0
                    self.hoverProgress = 0.0
                    self.targetHoverProgress = 0.0
                    self.hoverVelocity = 0.0
                } else {
                    stillAnimating = true
                }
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

        // Never draw the hover droplet while dragging an item onto the notch (Dynamic Island takes over)
        guard !isDragTargeted else { return }

        let p = max(0.0, min(1.3, showHoverGlow ? hoverProgress : 0.0))
        guard p > 0.01 || bridgeProgress > 0.01 else { return }

        let cx = bounds.midX

        let fullNotchW = max(90, bounds.width - 48)

        // Smooth cross-morph: as the docked bridge grows out of the notch,
        // the hanging droplet flows continuously into it (zero hard-cut!).
        if bridgeProgress > 0.01 {
            drawDockedBridge(
                ctx: ctx,
                cx: cx,
                notchBottomY: extraBottom,
                bridgeHeight: NotchGeometry.dockedTopGap * bridgeProgress,
                alpha: bridgeProgress
            )
            let residualDroplet = p * max(0.0, 1.0 - bridgeProgress * 1.4)
            if residualDroplet > 0.02 {
                drawHangingMeniscus(
                    ctx: ctx,
                    cx: cx,
                    notchBottomY: extraBottom,
                    width: (fullNotchW * 0.72) * min(1.0, p),
                    depth: 16.0 * residualDroplet,
                    alpha: residualDroplet
                )
            }
            return
        }

        // Solid pitch-black liquid drop tucked strictly inside the hardware notch's flat bottom edge
        // (never exceeds left/right notch bounds or engulfs the notch on hover alone).
        drawHangingMeniscus(
            ctx: ctx,
            cx: cx,
            notchBottomY: extraBottom,
            width: (fullNotchW * 0.72) * min(1.0, p),
            depth: 16.0 * p,
            alpha: min(1.0, p)
        )
    }

    private func drawDockedBridge(
        ctx: CGContext,
        cx: CGFloat,
        notchBottomY: CGFloat,
        bridgeHeight: CGFloat,
        alpha: CGFloat
    ) {
        let bottomY = notchBottomY - bridgeHeight - 2
        guard bridgeHeight > 0.5 else { return }

        let fullNotchW = max(90, bounds.width - 48)
        // Flush all the way to the very top edge of the screen (bounds.maxY), engulfing the entire
        // hardware notch (+6pt wider each side) in solid pitch-black, and overlapping 2pt onto the
        // panel's solid-black top edge to eliminate any 1px anti-aliased window seam.
        let topY = bounds.maxY
        let topHalfW: CGFloat = (fullNotchW * 0.50 + 6) * alpha
        let botHalfW: CGFloat = topHalfW + 14 * alpha

        let fillPath = CGMutablePath()
        fillPath.move(to: CGPoint(x: cx - topHalfW, y: topY))
        fillPath.addLine(to: CGPoint(x: cx - topHalfW, y: notchBottomY))
        fillPath.addQuadCurve(
            to: CGPoint(x: cx - botHalfW, y: bottomY),
            control: CGPoint(x: cx - topHalfW, y: bottomY)
        )
        fillPath.addLine(to: CGPoint(x: cx + botHalfW, y: bottomY))
        fillPath.addQuadCurve(
            to: CGPoint(x: cx + topHalfW, y: notchBottomY),
            control: CGPoint(x: cx + topHalfW, y: bottomY)
        )
        fillPath.addLine(to: CGPoint(x: cx + topHalfW, y: topY))
        fillPath.closeSubpath()

        ctx.saveGState()
        ctx.addPath(fillPath)
        ctx.setFillColor(CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: alpha))
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawHangingMeniscus(
        ctx: CGContext,
        cx: CGFloat,
        notchBottomY: CGFloat,
        width: CGFloat,
        depth: CGFloat,
        alpha: CGFloat
    ) {
        let halfW = width * 0.5
        let topY = notchBottomY + 1
        let bottomY = notchBottomY - depth

        let path = CGMutablePath()
        path.move(to: CGPoint(x: cx - halfW, y: topY))
        path.addCurve(
            to: CGPoint(x: cx, y: bottomY),
            control1: CGPoint(x: cx - halfW * 0.42, y: topY),
            control2: CGPoint(x: cx - halfW * 0.34, y: bottomY)
        )
        path.addCurve(
            to: CGPoint(x: cx + halfW, y: topY),
            control1: CGPoint(x: cx + halfW * 0.34, y: bottomY),
            control2: CGPoint(x: cx + halfW * 0.42, y: topY)
        )
        path.closeSubpath()

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -2),
            blur: 8,
            color: CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.35 * alpha)
        )
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: alpha))
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawFallingDrop(
        ctx: CGContext,
        colorSpace: CGColorSpace,
        cx: CGFloat,
        cy: CGFloat,
        width: CGFloat,
        height: CGFloat,
        alpha: CGFloat
    ) {
        let rect = CGRect(x: cx - width / 2, y: cy - height / 2, width: width, height: height)
        let path = CGPath(ellipseIn: rect, transform: nil)

        ctx.saveGState()
        ctx.setShadow(
            offset: .zero,
            blur: 10,
            color: CGColor(red: 0.36, green: 0.84, blue: 1.0, alpha: 0.55 * alpha)
        )
        ctx.addPath(path)
        ctx.clip()

        let colors = [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.75 * alpha),
            CGColor(red: 0.44, green: 0.84, blue: 1.0, alpha: 0.48 * alpha),
            CGColor(red: 0.25, green: 0.58, blue: 1.0, alpha: 0.18 * alpha)
        ] as CFArray

        if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0]) {
            ctx.drawRadialGradient(
                grad,
                startCenter: CGPoint(x: cx - width * 0.15, y: cy + height * 0.12),
                startRadius: 0.5,
                endCenter: CGPoint(x: cx, y: cy),
                endRadius: max(width, height) * 0.6,
                options: []
            )
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.65 * alpha))
        ctx.setLineWidth(1.0)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
