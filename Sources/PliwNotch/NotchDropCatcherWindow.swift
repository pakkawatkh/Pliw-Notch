import AppKit
import Combine
import PliwNotchCore
import QuartzCore

enum DropCatcherZone: Equatable {
    case shelf
    case airDrop
}

enum CornerBarPresentationMode: Equatable {
    case hoverLauncher
    case fileDragDrop
}

/// Dual-corner 120Hz ProMotion GPU-composited Radial Fan Launcher & File-Drag Drop Catcher:
/// - **Pre-warmed persistent windows (`alphaValue = 0` when idle):** 0ms WindowServer surface creation hitch.
/// - **Pure `CALayer` / `CATransform3D` GPU rendering driven by `NSScreen.displayLink` at 120Hz:**
///   0 SwiftUI relayouts and 0 `NSVisualEffectView` CPU backdrop updates during motion.
final class NotchDropCatcherController: ObservableObject {
    let config: PliwNotchConfig
    let leftUnit: CornerRadialUnitController
    let rightUnit: CornerRadialUnitController

    var onDropToShelf: ((NSPasteboard) -> NSImage?)? {
        didSet {
            leftUnit.onDropToShelf = onDropToShelf
            rightUnit.onDropToShelf = onDropToShelf
        }
    }

    var onDropToAirDrop: ((NSPasteboard) -> NSImage?)? {
        didSet {
            leftUnit.onDropToAirDrop = onDropToAirDrop
            rightUnit.onDropToAirDrop = onDropToAirDrop
        }
    }

    var onOpenFinderAtCorner: ((DropCornerPosition, _ expandShelf: Bool) -> Void)? {
        didSet {
            leftUnit.onOpenFinder = { [weak self] expandShelf in
                self?.retract()
                self?.onOpenFinderAtCorner?(.bottomLeft, expandShelf)
            }
            rightUnit.onOpenFinder = { [weak self] expandShelf in
                self?.retract()
                self?.onOpenFinderAtCorner?(.bottomRight, expandShelf)
            }
        }
    }

    var isPanelOpenProvider: (() -> Bool)?

    private var geometry: NotchGeometry
    private var leftTipWindow: CornerTipInterceptorWindow!
    private var rightTipWindow: CornerTipInterceptorWindow!
    private var dragWatchdogTimer: Timer?
    private var hoverHoldWorkItem: DispatchWorkItem?
    private var globalHoverMonitor: Any?
    private var localHoverMonitor: Any?
    private var isDragModeActive: Bool = false

    var activeWindows: [NSWindow] {
        var list: [NSWindow] = []
        if leftUnit.isExpanded, let w = leftUnit.panelWindow { list.append(w) }
        if rightUnit.isExpanded, let w = rightUnit.panelWindow { list.append(w) }
        if let lt = leftTipWindow { list.append(lt) }
        if let rt = rightTipWindow { list.append(rt) }
        return list
    }

    init(config: PliwNotchConfig, geometry: NotchGeometry, shelfModel: ShelfModel) {
        self.config = config
        self.geometry = geometry
        self.leftUnit = CornerRadialUnitController(
            corner: .bottomLeft,
            config: config,
            geometry: geometry,
            shelfModel: shelfModel
        )
        self.rightUnit = CornerRadialUnitController(
            corner: .bottomRight,
            config: config,
            geometry: geometry,
            shelfModel: shelfModel
        )

        self.leftTipWindow = CornerTipInterceptorWindow(
            frame: Self.tipFrame(for: .bottomLeft, geometry: geometry)
        )
        self.rightTipWindow = CornerTipInterceptorWindow(
            frame: Self.tipFrame(for: .bottomRight, geometry: geometry)
        )

        wireCornerTipWindows()
        syncCornerTipVisibility()
        startCornerDismissMonitors()
    }

    deinit {
        stopCornerDismissMonitors()
        dragWatchdogTimer?.invalidate()
        hoverHoldWorkItem?.cancel()
        leftTipWindow?.orderOut(nil)
        rightTipWindow?.orderOut(nil)
    }

    func prewarmWindows() {
        guard geometry.hasHardwareNotch || config.enableOnExternalDisplays else { return }
        leftUnit.prewarm()
        rightUnit.prewarm()
    }

    private static let tipSize: CGFloat = 14

    private static func tipFrame(for corner: DropCornerPosition, geometry: NotchGeometry) -> CGRect {
        let x: CGFloat = (corner == .bottomLeft)
            ? geometry.screenFrame.minX
            : (geometry.screenFrame.maxX - tipSize)
        let y = geometry.screenFrame.minY
        return CGRect(x: x, y: y, width: tipSize, height: tipSize)
    }

    private func wireCornerTipWindows() {
        leftTipWindow.onClicked = { [weak self] in
            guard let self = self else { return }
            self.hoverHoldWorkItem?.cancel()
            self.retract()
            self.onOpenFinderAtCorner?(.bottomLeft, false)
        }
        rightTipWindow.onClicked = { [weak self] in
            guard let self = self else { return }
            self.hoverHoldWorkItem?.cancel()
            self.retract()
            self.onOpenFinderAtCorner?(.bottomRight, false)
        }

        leftTipWindow.onHoverEntered = { [weak self] in
            self?.scheduleHoverLauncher(for: .bottomLeft)
        }
        rightTipWindow.onHoverEntered = { [weak self] in
            self?.scheduleHoverLauncher(for: .bottomRight)
        }
    }

    private func syncCornerTipVisibility() {
        let enabled = geometry.hasHardwareNotch || config.enableOnExternalDisplays
        if enabled {
            leftTipWindow.setFrame(Self.tipFrame(for: .bottomLeft, geometry: geometry), display: true)
            rightTipWindow.setFrame(Self.tipFrame(for: .bottomRight, geometry: geometry), display: true)
            leftTipWindow.ignoresMouseEvents = isDragModeActive
            rightTipWindow.ignoresMouseEvents = isDragModeActive
            leftTipWindow.orderFrontRegardless()
            rightTipWindow.orderFrontRegardless()
        } else {
            leftTipWindow.orderOut(nil)
            rightTipWindow.orderOut(nil)
            leftUnit.tearDownIfDisabled()
            rightUnit.tearDownIfDisabled()
        }
    }

    func updateGeometry(_ newGeometry: NotchGeometry) {
        self.geometry = newGeometry
        leftUnit.updateGeometry(newGeometry)
        rightUnit.updateGeometry(newGeometry)
        syncCornerTipVisibility()
    }

    func showForDrag() {
        hoverHoldWorkItem?.cancel()
        hoverHoldWorkItem = nil
        isDragModeActive = true
        leftTipWindow.ignoresMouseEvents = true
        rightTipWindow.ignoresMouseEvents = true

        leftUnit.show(mode: .fileDragDrop)
        rightUnit.show(mode: .fileDragDrop)
        updateDragHoverZonesFromCursor()
        startDragWatchdogIfNeeded()
    }

    func scheduleRetractIfNotHovering(delay: TimeInterval = 0.12) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            if self.isDragModeActive {
                let isLeftMouseDown = (NSEvent.pressedMouseButtons & 1) != 0
                if isLeftMouseDown {
                    self.updateDragHoverZonesFromCursor()
                    return
                }
                self.retract()
            }
        }
    }

    func handleDrop(pasteboard: NSPasteboard, zone: DropCatcherZone, corner: DropCornerPosition = .bottomRight) -> Bool {
        dragWatchdogTimer?.invalidate()
        dragWatchdogTimer = nil
        isDragModeActive = false
        leftTipWindow.ignoresMouseEvents = false
        rightTipWindow.ignoresMouseEvents = false

        let targetUnit = (corner == .bottomLeft) ? leftUnit : rightUnit
        let otherUnit = (corner == .bottomLeft) ? rightUnit : leftUnit
        otherUnit.retract()
        return targetUnit.handleDrop(pasteboard: pasteboard, zone: zone)
    }

    func retract() {
        hoverHoldWorkItem?.cancel()
        hoverHoldWorkItem = nil
        dragWatchdogTimer?.invalidate()
        dragWatchdogTimer = nil
        isDragModeActive = false
        leftTipWindow?.ignoresMouseEvents = false
        rightTipWindow?.ignoresMouseEvents = false
        leftUnit.retract()
        rightUnit.retract()
    }

    private func updateDragHoverZonesFromCursor() {
        let mouse = NSEvent.mouseLocation
        leftUnit.updateHoveredZone(screenMouse: mouse)
        rightUnit.updateHoveredZone(screenMouse: mouse)
    }

    private func startDragWatchdogIfNeeded() {
        guard dragWatchdogTimer == nil else { return }
        let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] t in
            guard let self = self else {
                t.invalidate()
                return
            }
            guard !self.leftUnit.isAbsorbing && !self.rightUnit.isAbsorbing else { return }
            let isLeftMouseDown = (NSEvent.pressedMouseButtons & 1) != 0
            if !isLeftMouseDown {
                self.retract()
                return
            }
            self.updateDragHoverZonesFromCursor()
        }
        RunLoop.main.add(timer, forMode: .common)
        dragWatchdogTimer = timer
    }

    private func scheduleHoverLauncher(for corner: DropCornerPosition) {
        guard !isDragModeActive,
              (NSEvent.pressedMouseButtons & 1) == 0,
              isPanelOpenProvider?() != true else { return }

        let unit = (corner == .bottomLeft) ? leftUnit : rightUnit
        if unit.isExpanded && unit.mode == .hoverLauncher {
            return
        }

        hoverHoldWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self,
                  !self.isDragModeActive,
                  (NSEvent.pressedMouseButtons & 1) == 0,
                  self.isPanelOpenProvider?() != true else { return }
            let tipRect = Self.tipFrame(for: corner, geometry: self.geometry).insetBy(dx: -6, dy: -6)
            guard tipRect.contains(NSEvent.mouseLocation) else { return }

            if corner == .bottomLeft {
                self.rightUnit.retract()
                self.leftUnit.show(mode: .hoverLauncher)
            } else {
                self.leftUnit.retract()
                self.rightUnit.show(mode: .hoverLauncher)
            }
        }
        hoverHoldWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035, execute: work)
    }

    private func startCornerDismissMonitors() {
        if globalHoverMonitor == nil {
            globalHoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
                self?.evaluateHoverDismiss()
            }
        }
        if localHoverMonitor == nil {
            localHoverMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
                self?.evaluateHoverDismiss()
                return event
            }
        }
    }

    private func stopCornerDismissMonitors() {
        if let monitor = globalHoverMonitor {
            NSEvent.removeMonitor(monitor)
            globalHoverMonitor = nil
        }
        if let monitor = localHoverMonitor {
            NSEvent.removeMonitor(monitor)
            localHoverMonitor = nil
        }
    }

    private func evaluateHoverDismiss() {
        guard !isDragModeActive else { return }
        if isPanelOpenProvider?() == true {
            if leftUnit.isExpanded || rightUnit.isExpanded {
                leftUnit.retract()
                rightUnit.retract()
            }
            return
        }

        let mouse = NSEvent.mouseLocation
        if leftUnit.isExpanded && leftUnit.mode == .hoverLauncher {
            leftUnit.updateHoverLauncherHighlight(screenMouse: mouse)
            if leftUnit.distanceFromCorner(screenPoint: mouse) > CornerRadialUnitController.hoverDismissRadius {
                leftUnit.retract()
            }
        }
        if rightUnit.isExpanded && rightUnit.mode == .hoverLauncher {
            rightUnit.updateHoverLauncherHighlight(screenMouse: mouse)
            if rightUnit.distanceFromCorner(screenPoint: mouse) > CornerRadialUnitController.hoverDismissRadius {
                rightUnit.retract()
            }
        }
    }
}

/// Permanent 14×14pt non-activating invisible interceptor strictly at the bottom-left and bottom-right
/// corner pixels so clicking the corner opens Express Finder immediately in-app without leaking clicks
/// to macOS Desktop Wallpaper.
private final class CornerTipInterceptorWindow: NSPanel {
    private let tipView: CornerTipHitView

    var onClicked: (() -> Void)? {
        get { tipView.onClicked }
        set { tipView.onClicked = newValue }
    }

    var onHoverEntered: (() -> Void)? {
        get { tipView.onHoverEntered }
        set { tipView.onHoverEntered = newValue }
    }

    init(frame: CGRect) {
        self.tipView = CornerTipHitView(frame: CGRect(origin: .zero, size: frame.size))
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 3)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.hidesOnDeactivate = false
        self.isMovable = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        self.contentView = tipView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class CornerTipHitView: NSView {
    var onClicked: (() -> Void)?
    var onHoverEntered: (() -> Void)?
    private var trackingRef: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.005).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverEntered?()
    }

    override func mouseDown(with event: NSEvent) {
        onClicked?()
    }
}

/// Drives one corner's pre-warmed radial fan window using pure CoreAnimation GPU layers
/// and a native 120Hz ProMotion display link (`CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)`).
final class CornerRadialUnitController {
    static let windowWidth: CGFloat = 104
    static let windowHeight: CGFloat = 108
    static let arcRadius: CGFloat = 68
    static let singleHoverOrbRadius: CGFloat = 46
    static let singleHoverOrbAngleDeg: Double = 45.0
    static let orbSize: CGFloat = 44
    static let upperOrbAngleDeg: Double = 68.0
    static let lowerOrbAngleDeg: Double = 23.0
    static let splitMidAngleDeg: Double = 45.5
    static let hoverDismissRadius: CGFloat = 96

    let corner: DropCornerPosition
    let config: PliwNotchConfig
    let shelfModel: ShelfModel

    private(set) var isExpanded: Bool = false
    private(set) var mode: CornerBarPresentationMode = .fileDragDrop
    private(set) var hoveredZone: DropCatcherZone? = nil
    private(set) var isHoverLauncherOrbActive: Bool = false
    private(set) var isAbsorbing: Bool = false

    var onDropToShelf: ((NSPasteboard) -> NSImage?)?
    var onDropToAirDrop: ((NSPasteboard) -> NSImage?)?
    var onOpenFinder: ((_ expandShelf: Bool) -> Void)?

    private var window: CornerRadialPanel?
    private var canvasView: RadialCornerLayerView?
    private var geometry: NotchGeometry
    private var retractWorkItem: DispatchWorkItem?
    private var lifecycleGeneration: UInt64 = 0
    private var cancellables = Set<AnyCancellable>()

    var panelWindow: NSWindow? { window }

    init(corner: DropCornerPosition, config: PliwNotchConfig, geometry: NotchGeometry, shelfModel: ShelfModel) {
        self.corner = corner
        self.config = config
        self.geometry = geometry
        self.shelfModel = shelfModel

        shelfModel.$items
            .map(\.count)
            .removeDuplicates()
            .sink { [weak self] count in
                self?.canvasView?.updateBadgeCount(count)
            }
            .store(in: &cancellables)
    }

    func prewarm() {
        let panel = ensureWindow()
        panel.setFrame(computeFanFrame(), display: false)
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()
    }

    func tearDownIfDisabled() {
        retractWorkItem?.cancel()
        isExpanded = false
        canvasView?.stopDisplayLink()
        window?.orderOut(nil)
    }

    func updateGeometry(_ newGeometry: NotchGeometry) {
        self.geometry = newGeometry
        if let window = window {
            window.setFrame(computeFanFrame(), display: true)
            canvasView?.relayoutLayers()
        }
    }

    func cornerOriginScreenPoint() -> CGPoint {
        switch corner {
        case .bottomLeft:
            return CGPoint(x: geometry.screenFrame.minX, y: geometry.screenFrame.minY)
        case .bottomRight:
            return CGPoint(x: geometry.screenFrame.maxX, y: geometry.screenFrame.minY)
        }
    }

    func distanceFromCorner(screenPoint: CGPoint) -> CGFloat {
        let origin = cornerOriginScreenPoint()
        return hypot(screenPoint.x - origin.x, screenPoint.y - origin.y)
    }

    func polarZone(forScreenPoint pt: CGPoint) -> DropCatcherZone? {
        let frame = computeFanFrame()
        guard frame.contains(pt) else { return nil }
        let dx = (corner == .bottomLeft) ? max(0.001, pt.x - frame.minX) : max(0.001, frame.maxX - pt.x)
        let dy = max(0, pt.y - frame.minY)
        let dist = hypot(dx, dy)
        guard dist <= Self.windowWidth + 8 else { return nil }
        let angleDeg = atan2(dy, dx) * 180.0 / .pi
        return (Double(angleDeg) >= Self.splitMidAngleDeg) ? .shelf : .airDrop
    }

    func show(mode newMode: CornerBarPresentationMode) {
        lifecycleGeneration &+= 1
        retractWorkItem?.cancel()
        retractWorkItem = nil

        let modeChanged = (mode != newMode)
        mode = newMode
        isAbsorbing = false

        let panel = ensureWindow()
        let targetFrame = computeFanFrame()
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: false)
        }
        panel.ignoresMouseEvents = false
        if panel.alphaValue < 1.0 {
            panel.alphaValue = 1.0
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }

        isExpanded = true
        canvasView?.updateBadgeCount(shelfModel.items.count)
        canvasView?.setMode(newMode, resetIfHidden: !isExpanded || modeChanged)
        canvasView?.animateTo(expanded: true, absorbing: false)
    }

    func updateHoveredZone(screenMouse: CGPoint) {
        guard mode == .fileDragDrop else { return }
        let z = polarZone(forScreenPoint: screenMouse)
        if hoveredZone != z {
            hoveredZone = z
            canvasView?.setHoveredZone(z)
        }
    }

    func updateHoverLauncherHighlight(screenMouse: CGPoint) {
        guard mode == .hoverLauncher else { return }
        let dist = distanceFromCorner(screenPoint: screenMouse)
        let active = (dist >= 16 && dist <= 78)
        if isHoverLauncherOrbActive != active {
            isHoverLauncherOrbActive = active
            canvasView?.setSingleFinderHighlighted(active)
        }
    }

    func setHoveredZoneFromDragView(_ zone: DropCatcherZone?) {
        if hoveredZone != zone {
            hoveredZone = zone
            canvasView?.setHoveredZone(zone)
        }
    }

    func setModeFromDragView(_ newMode: CornerBarPresentationMode) {
        if mode != newMode {
            mode = newMode
            canvasView?.setMode(newMode, resetIfHidden: false)
        }
    }

    func handleDrop(pasteboard: NSPasteboard, zone: DropCatcherZone) -> Bool {
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        retractWorkItem?.cancel()
        hoveredZone = nil
        canvasView?.setHoveredZone(nil)

        let icon: NSImage?
        switch zone {
        case .shelf:
            icon = onDropToShelf?(pasteboard)
        case .airDrop:
            icon = onDropToAirDrop?(pasteboard)
        }

        guard let icon else {
            retract()
            return false
        }

        if zone == .airDrop {
            retract()
            return true
        }

        let panel = ensureWindow()
        panel.ignoresMouseEvents = true
        panel.alphaValue = 1.0
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        isExpanded = true
        isAbsorbing = true
        canvasView?.setAbsorbingIcon(icon)
        canvasView?.animateTo(expanded: true, absorbing: true)

        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen else { return }
            self.isAbsorbing = false
            self.retract()
        }
        retractWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
        return true
    }

    func retract() {
        lifecycleGeneration &+= 1
        retractWorkItem?.cancel()
        retractWorkItem = nil
        hoveredZone = nil
        isHoverLauncherOrbActive = false
        isAbsorbing = false
        isExpanded = false
        // Stay pre-warmed on WindowServer with ignoresMouseEvents = true (0ms hitch on next pop-up!)
        window?.ignoresMouseEvents = true
        canvasView?.setHoveredZone(nil)
        canvasView?.setSingleFinderHighlighted(false)
        canvasView?.animateTo(expanded: false, absorbing: false)
    }

    func computeFanFrame() -> CGRect {
        let x: CGFloat
        switch corner {
        case .bottomLeft:
            x = geometry.screenFrame.minX
        case .bottomRight:
            x = geometry.screenFrame.maxX - Self.windowWidth
        }
        let y = geometry.screenFrame.minY
        return CGRect(x: x, y: y, width: Self.windowWidth, height: Self.windowHeight)
    }

    private func ensureWindow() -> CornerRadialPanel {
        if let existing = window {
            return existing
        }
        let frame = computeFanFrame()
        let panel = CornerRadialPanel(contentRect: frame, unit: self)
        self.window = panel
        self.canvasView = panel.canvasView
        self.canvasView?.onFullyRetracted = { [weak panel, weak self] in
            guard let self = self, !self.isExpanded else { return }
            // Keep GPU surface warm at alpha 0 instead of orderOut(nil)
            panel?.alphaValue = 0.0
        }
        return panel
    }
}

private final class CornerRadialPanel: NSPanel {
    let canvasView: RadialCornerLayerView

    init(contentRect: CGRect, unit: CornerRadialUnitController) {
        self.canvasView = RadialCornerLayerView(
            frame: CGRect(origin: .zero, size: contentRect.size),
            unit: unit
        )
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 2)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.hidesOnDeactivate = false
        self.isMovable = false
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle,
            .transient
        ]

        self.canvasView.autoresizingMask = [.width, .height]
        self.contentView = canvasView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 100% CoreAnimation GPU-composited radial quarter-circle view driven at 120Hz ProMotion.
/// Zero SwiftUI `NSHostingView`, zero `NSVisualEffectView` CPU re-blurring, zero per-frame allocations.
private final class RadialCornerLayerView: NSView {
    weak var unit: CornerRadialUnitController?
    var onFullyRetracted: (() -> Void)?

    private let isLeft: Bool
    private let auraLayer = CALayer()
    private let arcTrackLayer = CAShapeLayer()
    private let finderOrb: RadialOrbLayer
    private let shelfOrb: RadialOrbLayer
    private let airDropOrb: RadialOrbLayer

    // 120Hz ProMotion DisplayLink + fallback high-rate timer
    private var displayLinkObj: AnyObject?
    private var fallbackTimer: Timer?
    private var lastTickTime: CFTimeInterval = 0

    // Analytical / sub-stepped spring state
    private var expandProgress: CGFloat = 0.0
    private var expandVelocity: CGFloat = 0.0
    private var targetExpand: CGFloat = 0.0

    private var absorbProgress: CGFloat = 0.0
    private var absorbVelocity: CGFloat = 0.0
    private var targetAbsorb: CGFloat = 0.0

    private var finderHover: CGFloat = 0.0
    private var targetFinderHover: CGFloat = 0.0
    private var shelfHover: CGFloat = 0.0
    private var targetShelfHover: CGFloat = 0.0
    private var airDropHover: CGFloat = 0.0
    private var targetAirDropHover: CGFloat = 0.0

    private var currentMode: CornerBarPresentationMode = .fileDragDrop

    init(frame frameRect: NSRect, unit: CornerRadialUnitController) {
        self.unit = unit
        self.isLeft = (unit.corner == .bottomLeft)
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0

        self.finderOrb = RadialOrbLayer(
            symbolName: "folder.fill",
            topColor: NSColor(calibratedRed: 0.42, green: 0.84, blue: 1.0, alpha: 1.0),
            bottomColor: NSColor(calibratedRed: 0.22, green: 0.54, blue: 1.0, alpha: 1.0),
            glowColor: NSColor(calibratedRed: 0.36, green: 0.78, blue: 1.0, alpha: 1.0),
            scale: scale
        )
        self.shelfOrb = RadialOrbLayer(
            symbolName: "tray.and.arrow.down.fill",
            topColor: NSColor(calibratedRed: 0.42, green: 0.84, blue: 1.0, alpha: 1.0),
            bottomColor: NSColor(calibratedRed: 0.24, green: 0.56, blue: 1.0, alpha: 1.0),
            glowColor: NSColor(calibratedRed: 0.36, green: 0.82, blue: 1.0, alpha: 1.0),
            scale: scale
        )
        self.airDropOrb = RadialOrbLayer(
            symbolName: "airplayaudio",
            topColor: NSColor(calibratedRed: 0.34, green: 0.92, blue: 0.74, alpha: 1.0),
            bottomColor: NSColor(calibratedRed: 0.18, green: 0.70, blue: 0.98, alpha: 1.0),
            glowColor: NSColor(calibratedRed: 0.30, green: 0.88, blue: 0.82, alpha: 1.0),
            scale: scale
        )

        super.init(frame: frameRect)
        wantsLayer = true
        guard let root = self.layer else { return }
        root.backgroundColor = NSColor.black.withAlphaComponent(0.004).cgColor
        root.masksToBounds = true

        auraLayer.contents = Self.sharedAuraImage
        auraLayer.bounds = CGRect(x: 0, y: 0, width: 192, height: 192)
        auraLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        auraLayer.opacity = 0
        root.addSublayer(auraLayer)

        arcTrackLayer.fillColor = nil
        arcTrackLayer.strokeColor = NSColor.white.withAlphaComponent(0.16).cgColor
        arcTrackLayer.lineWidth = 1.2
        arcTrackLayer.lineCap = .round
        arcTrackLayer.opacity = 0
        root.addSublayer(arcTrackLayer)

        root.addSublayer(finderOrb)
        root.addSublayer(shelfOrb)
        root.addSublayer(airDropOrb)

        var types: [NSPasteboard.PasteboardType] = [
            .fileURL, .URL, .png, .tiff, .string,
            NSPasteboard.PasteboardType("NSFilenamesPboardType"),
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.image")
        ]
        types.append(contentsOf: NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        registerForDraggedTypes(types)

        relayoutLayers()
        applyTransforms()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopDisplayLink()
    }

    override func layout() {
        super.layout()
        relayoutLayers()
    }

    func relayoutLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let cornerPt = CGPoint(x: isLeft ? 0 : bounds.width, y: 0)
        auraLayer.position = cornerPt

        arcTrackLayer.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
        arcTrackLayer.anchorPoint = CGPoint(x: isLeft ? 0.0 : 1.0, y: 0.0)
        arcTrackLayer.position = cornerPt

        let arcPath = CGMutablePath()
        let localCenter = CGPoint(x: isLeft ? 0 : bounds.width, y: 0)
        let r = CornerRadialUnitController.arcRadius
        if isLeft {
            arcPath.addArc(
                center: localCenter,
                radius: r,
                startAngle: 14.0 * .pi / 180.0,
                endAngle: 78.0 * .pi / 180.0,
                clockwise: false
            )
        } else {
            arcPath.addArc(
                center: localCenter,
                radius: r,
                startAngle: 102.0 * .pi / 180.0,
                endAngle: 166.0 * .pi / 180.0,
                clockwise: false
            )
        }
        arcTrackLayer.path = arcPath
        CATransaction.commit()
    }

    func updateBadgeCount(_ count: Int) {
        finderOrb.setBadgeCount(count)
    }

    func setMode(_ mode: CornerBarPresentationMode, resetIfHidden: Bool) {
        if currentMode != mode {
            currentMode = mode
            if expandProgress < 0.04 || resetIfHidden {
                expandProgress = 0.0
                expandVelocity = 0.0
            }
            shelfOrb.restoreDefaultIcon()
            applyTransforms()
        }
    }

    func setHoveredZone(_ zone: DropCatcherZone?) {
        targetShelfHover = (zone == .shelf) ? 1.0 : 0.0
        targetAirDropHover = (zone == .airDrop) ? 1.0 : 0.0
        ensureDisplayLinkRunning()
    }

    func setSingleFinderHighlighted(_ highlighted: Bool) {
        targetFinderHover = highlighted ? 1.0 : 0.0
        ensureDisplayLinkRunning()
    }

    func setAbsorbingIcon(_ image: NSImage) {
        shelfOrb.setCustomIcon(image)
        absorbProgress = 0.0
        absorbVelocity = 0.0
    }

    func animateTo(expanded: Bool, absorbing: Bool) {
        targetExpand = expanded ? 1.0 : 0.0
        targetAbsorb = absorbing ? 1.0 : 0.0
        if expanded && !absorbing && expandProgress <= 0.001 {
            shelfOrb.restoreDefaultIcon()
        }
        ensureDisplayLinkRunning()
    }

    // MARK: - 120Hz ProMotion DisplayLink Driver

    private func ensureDisplayLinkRunning() {
        if #available(macOS 14.0, *) {
            if let link = displayLinkObj as? CADisplayLink {
                if link.isPaused {
                    lastTickTime = CACurrentMediaTime()
                    link.isPaused = false
                }
                return
            }
            let link = self.displayLink(target: self, selector: #selector(handleDisplayLinkTick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            lastTickTime = CACurrentMediaTime()
            link.add(to: .main, forMode: .common)
            displayLinkObj = link
            return
        }

        if fallbackTimer == nil {
            lastTickTime = CACurrentMediaTime()
            let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                self?.stepAnimationFrame()
            }
            RunLoop.main.add(t, forMode: .common)
            fallbackTimer = t
        }
    }

    func stopDisplayLink() {
        if #available(macOS 14.0, *) {
            if let link = displayLinkObj as? CADisplayLink {
                link.invalidate()
            }
            displayLinkObj = nil
        }
        fallbackTimer?.invalidate()
        fallbackTimer = nil
    }

    private func pauseDisplayLink() {
        if #available(macOS 14.0, *) {
            if let link = displayLinkObj as? CADisplayLink {
                link.isPaused = true
            }
        } else {
            fallbackTimer?.invalidate()
            fallbackTimer = nil
        }
    }

    @objc private func handleDisplayLinkTick(_ sender: AnyObject) {
        stepAnimationFrame()
    }

    private func stepAnimationFrame() {
        let now = CACurrentMediaTime()
        let rawDT = now - lastTickTime
        lastTickTime = now
        let dt = CGFloat(min(1.0 / 24.0, max(1.0 / 240.0, rawDT)))

        // Expand uses lively responsive ProMotion spring; retract uses crisp smooth settle
        let stiffness: CGFloat = (targetExpand > 0.5) ? 540.0 : 660.0
        let damping: CGFloat = (targetExpand > 0.5) ? 33.0 : 48.0

        var rem = dt
        let maxStep: CGFloat = 1.0 / 240.0
        while rem > 0.00001 {
            let h = min(rem, maxStep)
            let acc = stiffness * (targetExpand - expandProgress) - damping * expandVelocity
            expandVelocity += acc * h
            expandProgress += expandVelocity * h

            let absAcc = 620.0 * (targetAbsorb - absorbProgress) - 44.0 * absorbVelocity
            absorbVelocity += absAcc * h
            absorbProgress += absorbVelocity * h
            rem -= h
        }

        let hoverLerp = min(1.0, dt * 22.0)
        finderHover += (targetFinderHover - finderHover) * hoverLerp
        shelfHover += (targetShelfHover - shelfHover) * hoverLerp
        airDropHover += (targetAirDropHover - airDropHover) * hoverLerp

        let expandSettled = abs(targetExpand - expandProgress) < 0.0015 && abs(expandVelocity) < 0.008
        let absorbSettled = abs(targetAbsorb - absorbProgress) < 0.002 && abs(absorbVelocity) < 0.01
        let hoverSettled = abs(targetFinderHover - finderHover) < 0.004
            && abs(targetShelfHover - shelfHover) < 0.004
            && abs(targetAirDropHover - airDropHover) < 0.004

        if expandSettled {
            expandProgress = targetExpand
            expandVelocity = 0
        }
        if absorbSettled {
            absorbProgress = targetAbsorb
            absorbVelocity = 0
        }
        if hoverSettled {
            finderHover = targetFinderHover
            shelfHover = targetShelfHover
            airDropHover = targetAirDropHover
        }

        applyTransforms()

        if expandSettled && absorbSettled && hoverSettled {
            pauseDisplayLink()
            if targetExpand == 0.0 {
                shelfOrb.restoreDefaultIcon()
                onFullyRetracted?()
            }
        }
    }

    private func applyTransforms() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let p = expandProgress
        let clampedP = max(0.0, min(1.0, p))
        let auraRatio: CGFloat = (currentMode == .hoverLauncher) ? 0.80 : 1.0
        let auraScale = max(0.01, p * auraRatio)
        auraLayer.transform = CATransform3DMakeScale(auraScale, auraScale, 1.0)
        auraLayer.opacity = Float(clampedP * 0.92)

        if currentMode == .fileDragDrop {
            let trackScale = max(0.01, p)
            arcTrackLayer.transform = CATransform3DMakeScale(trackScale, trackScale, 1.0)
            arcTrackLayer.opacity = Float(clampedP)
        } else {
            arcTrackLayer.opacity = 0
        }

        if currentMode == .hoverLauncher {
            finderOrb.isHidden = false
            shelfOrb.isHidden = true
            airDropOrb.isHidden = true

            placeOrb(
                finderOrb,
                progress: p,
                radius: CornerRadialUnitController.singleHoverOrbRadius,
                targetAngleDeg: CornerRadialUnitController.singleHoverOrbAngleDeg,
                swirlSweepDeg: 40.0,
                hoverAmount: finderHover
            )
        } else {
            finderOrb.isHidden = true
            shelfOrb.isHidden = false
            airDropOrb.isHidden = false

            let effectiveShelfP = p * (1.0 - min(1.0, max(0.0, absorbProgress)))
            placeOrb(
                shelfOrb,
                progress: effectiveShelfP,
                radius: CornerRadialUnitController.arcRadius,
                targetAngleDeg: CornerRadialUnitController.upperOrbAngleDeg,
                swirlSweepDeg: 48.0,
                hoverAmount: shelfHover
            )
            placeOrb(
                airDropOrb,
                progress: p,
                radius: CornerRadialUnitController.arcRadius,
                targetAngleDeg: CornerRadialUnitController.lowerOrbAngleDeg,
                swirlSweepDeg: 34.0,
                hoverAmount: airDropHover
            )
        }

        CATransaction.commit()
    }

    private func placeOrb(
        _ orb: RadialOrbLayer,
        progress p: CGFloat,
        radius targetRadius: CGFloat,
        targetAngleDeg: Double,
        swirlSweepDeg: Double,
        hoverAmount: CGFloat
    ) {
        let clampedAlpha = Float(max(0.0, min(1.0, p * 1.4)))
        let baseScale = max(0.14, 0.20 + 0.80 * p)
        let finalScale = baseScale * (1.0 + 0.16 * hoverAmount)

        let currentRadius = targetRadius * p
        let angleDeg = (targetAngleDeg - swirlSweepDeg) + swirlSweepDeg * Double(p)
        let rad = angleDeg * .pi / 180.0

        let rawDX = currentRadius * CGFloat(cos(rad))
        let rawDY = currentRadius * CGFloat(sin(rad))
        let x = isLeft ? rawDX : (bounds.width - rawDX)
        let y = rawDY

        let spinRad = CGFloat((1.0 - Double(p)) * (isLeft ? -70.0 : 70.0) * .pi / 180.0)
        var t = CATransform3DMakeScale(finalScale, finalScale, 1.0)
        t = CATransform3DRotate(t, spinRad, 0, 0, 1)

        orb.position = CGPoint(x: x, y: y)
        orb.transform = t
        orb.opacity = clampedAlpha
        orb.applyHoverAmount(hoverAmount)
    }

    // MARK: - Hit-Testing, Click, and NSDraggingDestination

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let unit = unit, unit.isExpanded else { return nil }
        let local = convert(point, from: superview)
        let dx = isLeft ? max(0, local.x) : max(0, bounds.width - local.x)
        let dy = max(0, local.y)
        let maxHitRadius: CGFloat = (currentMode == .hoverLauncher) ? 80 : 102
        guard hypot(dx, dy) <= maxHitRadius else { return nil }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        if unit?.mode == .hoverLauncher {
            unit?.onOpenFinder?(false)
        }
    }

    private func zone(for sender: NSDraggingInfo) -> DropCatcherZone {
        let pt = convert(sender.draggingLocation, from: nil)
        let dx = isLeft ? max(0.001, pt.x) : max(0.001, bounds.width - pt.x)
        let dy = max(0, pt.y)
        let angleDeg = Double(atan2(dy, dx) * 180.0 / .pi)
        return (angleDeg >= CornerRadialUnitController.splitMidAngleDeg) ? .shelf : .airDrop
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        unit?.setModeFromDragView(.fileDragDrop)
        unit?.setHoveredZoneFromDragView(zone(for: sender))
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        unit?.setHoveredZoneFromDragView(zone(for: sender))
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        unit?.setHoveredZoneFromDragView(nil)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let targetZone = zone(for: sender)
        return unit?.handleDrop(pasteboard: sender.draggingPasteboard, zone: targetZone) ?? false
    }

    /// Pre-rendered smooth radial black aura texture (created once, zero per-frame CoreGraphics work).
    private static let sharedAuraImage: CGImage? = {
        let size = 192
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let colors = [
            CGColor(red: 0, green: 0, blue: 0, alpha: 0.62),
            CGColor(red: 0, green: 0, blue: 0, alpha: 0.24),
            CGColor(red: 0, green: 0, blue: 0, alpha: 0.0)
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.55, 1.0]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
            let center = CGPoint(x: CGFloat(size) / 2.0, y: CGFloat(size) / 2.0)
            ctx.drawRadialGradient(
                grad,
                startCenter: center,
                startRadius: 2,
                endCenter: center,
                endRadius: CGFloat(size) / 2.0,
                options: []
            )
        }
        return ctx.makeImage()
    }()
}

/// GPU-backed circular glass orb `CALayer` with pre-rendered gradient SF Symbol, explicit `shadowPath`,
/// smooth glow highlight overlay, and optional badge pill.
private final class RadialOrbLayer: CALayer {
    private let bgGradient = CAGradientLayer()
    private let glowFillLayer = CALayer()
    private let iconLayer = CALayer()
    private let badgeBgLayer = CALayer()
    private let badgeTextLayer = CATextLayer()

    private let defaultIconImage: CGImage?
    private let glowNSColor: NSColor
    private let baseBorderCG: CGColor
    private let activeBorderCG: CGColor

    init(
        symbolName: String,
        topColor: NSColor,
        bottomColor: NSColor,
        glowColor: NSColor,
        scale: CGFloat
    ) {
        self.glowNSColor = glowColor
        self.defaultIconImage = Self.renderGradientSymbol(
            symbolName: symbolName,
            pointSize: 17,
            topColor: topColor,
            bottomColor: bottomColor,
            scale: scale
        )
        self.baseBorderCG = NSColor.white.withAlphaComponent(0.22).cgColor
        self.activeBorderCG = glowColor.withAlphaComponent(0.95).cgColor

        super.init()

        let d = CornerRadialUnitController.orbSize
        self.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        self.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        self.contentsScale = scale

        // Explicit circular shadowPath so WindowServer renders shadow 100% on GPU
        self.shadowPath = CGPath(ellipseIn: self.bounds, transform: nil)
        self.shadowColor = NSColor.black.cgColor
        self.shadowOpacity = 0.42
        self.shadowRadius = 6
        self.shadowOffset = CGSize(width: 0, height: -2)

        bgGradient.frame = self.bounds
        bgGradient.cornerRadius = d / 2
        bgGradient.masksToBounds = true
        bgGradient.colors = [
            NSColor(calibratedRed: 0.14, green: 0.16, blue: 0.20, alpha: 0.94).cgColor,
            NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.08, alpha: 0.96).cgColor
        ]
        bgGradient.startPoint = CGPoint(x: 0.2, y: 1.0)
        bgGradient.endPoint = CGPoint(x: 0.8, y: 0.0)
        bgGradient.borderWidth = 1.0
        bgGradient.borderColor = baseBorderCG
        addSublayer(bgGradient)

        glowFillLayer.frame = self.bounds
        glowFillLayer.cornerRadius = d / 2
        glowFillLayer.backgroundColor = glowColor.withAlphaComponent(0.32).cgColor
        glowFillLayer.opacity = 0
        bgGradient.addSublayer(glowFillLayer)

        iconLayer.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        iconLayer.position = CGPoint(x: d / 2, y: d / 2)
        iconLayer.contentsGravity = .resizeAspect
        iconLayer.contentsScale = scale
        iconLayer.contents = defaultIconImage
        addSublayer(iconLayer)

        badgeBgLayer.backgroundColor = NSColor.controlAccentColor.cgColor
        badgeBgLayer.cornerRadius = 7
        badgeBgLayer.isHidden = true
        badgeBgLayer.contentsScale = scale

        badgeTextLayer.fontSize = 8.5
        badgeTextLayer.font = NSFont.systemFont(ofSize: 8.5, weight: .bold)
        badgeTextLayer.alignmentMode = .center
        badgeTextLayer.foregroundColor = NSColor.white.cgColor
        badgeTextLayer.contentsScale = scale
        badgeBgLayer.addSublayer(badgeTextLayer)
        addSublayer(badgeBgLayer)
    }

    override init(layer: Any) {
        self.defaultIconImage = nil
        self.glowNSColor = .systemBlue
        self.baseBorderCG = NSColor.white.withAlphaComponent(0.22).cgColor
        self.activeBorderCG = NSColor.systemBlue.cgColor
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyHoverAmount(_ amount: CGFloat) {
        let t = max(0.0, min(1.0, amount))
        glowFillLayer.opacity = Float(t)
        if t > 0.35 {
            bgGradient.borderColor = activeBorderCG
            bgGradient.borderWidth = 1.45
            shadowColor = glowNSColor.cgColor
            shadowOpacity = Float(0.38 + 0.25 * t)
            shadowRadius = 6 + 4 * t
        } else {
            bgGradient.borderColor = baseBorderCG
            bgGradient.borderWidth = 1.0
            shadowColor = NSColor.black.cgColor
            shadowOpacity = 0.42
            shadowRadius = 6
        }
        let iconScale = 1.0 + 0.14 * t
        iconLayer.transform = CATransform3DMakeScale(iconScale, iconScale, 1.0)
    }

    func setCustomIcon(_ image: NSImage) {
        var rect = CGRect(x: 0, y: 0, width: 56, height: 56)
        if let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
            iconLayer.contents = cg
            iconLayer.cornerRadius = 6
            iconLayer.masksToBounds = true
        }
    }

    func restoreDefaultIcon() {
        if iconLayer.contents as AnyObject? !== defaultIconImage as AnyObject? {
            iconLayer.contents = defaultIconImage
            iconLayer.cornerRadius = 0
            iconLayer.masksToBounds = false
        }
    }

    func setBadgeCount(_ count: Int) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if count <= 0 {
            badgeBgLayer.isHidden = true
        } else {
            let text = "\(min(count, 99))"
            badgeTextLayer.string = text
            let w: CGFloat = count >= 10 ? 18 : 14
            let h: CGFloat = 14
            let d = CornerRadialUnitController.orbSize
            badgeBgLayer.frame = CGRect(x: d - w + 2, y: d - h + 2, width: w, height: h)
            badgeBgLayer.cornerRadius = h / 2
            badgeTextLayer.frame = CGRect(x: 0, y: 1, width: w, height: h - 1)
            badgeBgLayer.isHidden = false
        }
        CATransaction.commit()
    }

    private static func renderGradientSymbol(
        symbolName: String,
        pointSize: CGFloat,
        topColor: NSColor,
        bottomColor: NSColor,
        scale: CGFloat
    ) -> CGImage? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else {
            return nil
        }

        let boxPt: CGFloat = 24
        let px = Int(ceil(boxPt * scale))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let maskCtx = CGContext(
            data: nil,
            width: px,
            height: px,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: maskCtx, flipped: false)
        maskCtx.scaleBy(x: scale, y: scale)
        let symSize = symbol.size
        let drawRect = NSRect(
            x: (boxPt - symSize.width) / 2,
            y: (boxPt - symSize.height) / 2,
            width: symSize.width,
            height: symSize.height
        )
        symbol.draw(in: drawRect)
        NSGraphicsContext.restoreGraphicsState()

        guard let maskImage = maskCtx.makeImage(),
              let outCtx = CGContext(
                  data: nil,
                  width: px,
                  height: px,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }

        let fullRect = CGRect(x: 0, y: 0, width: CGFloat(px), height: CGFloat(px))
        outCtx.clip(to: fullRect, mask: maskImage)

        let colors = [topColor.cgColor, bottomColor.cgColor] as CFArray
        if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
            outCtx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: CGFloat(px)),
                end: CGPoint(x: CGFloat(px), y: 0),
                options: []
            )
        }
        return outCtx.makeImage()
    }
}
