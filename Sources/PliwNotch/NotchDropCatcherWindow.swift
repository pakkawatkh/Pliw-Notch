import AppKit
import Combine
import PliwNotchCore
import SwiftUI

enum DropCatcherZone: Equatable {
    case shelf
    case airDrop
}

enum CornerBarPresentationMode: Equatable {
    case hoverLauncher
    case fileDragDrop
}

/// Dual-corner Radial Fan Launcher & File-Drag Drop Catcher anchored at BOTH true bottom corners:
/// - **Instant Zero-Leak Corner Click & Single Finder Hover Orb:** A permanent 14×14pt non-activating
///   hit window sits strictly at the bottom-left and bottom-right corner pixels (`0px` Dock overlap),
///   intercepting corner clicks 100% in-app (never leaking clicks through to macOS Wallpaper / Show Desktop).
///   Clicking the corner immediately toggles Express Finder; resting at the corner pops out **1 single
///   circular Express Finder orb** at 45°.
/// - **File Drag Anywhere on Screen:** Circular icon-only **Drop Shelf** (`68°`) and **AirDrop** (`23°`)
///   orbs shoot out along a curved quarter-circle arc from both bottom corners simultaneously.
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
        [
            leftUnit.panelWindow,
            rightUnit.panelWindow,
            leftTipWindow,
            rightTipWindow
        ].compactMap { $0 }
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
        }
    }

    func updateGeometry(_ newGeometry: NotchGeometry) {
        self.geometry = newGeometry
        leftUnit.updateGeometry(newGeometry)
        rightUnit.updateGeometry(newGeometry)
        syncCornerTipVisibility()
    }

    /// Immediately shoots out BOTH Bottom-Left and Bottom-Right radial corner arcs for an active file drag.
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

    // MARK: - Drag Watchdog

    private func updateDragHoverZonesFromCursor() {
        let mouse = NSEvent.mouseLocation
        leftUnit.updateHoveredZone(screenMouse: mouse)
        rightUnit.updateHoveredZone(screenMouse: mouse)
    }

    private func startDragWatchdogIfNeeded() {
        guard dragWatchdogTimer == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] t in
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

    // MARK: - Corner Hover & Dismiss Tracking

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
            let tipRect = Self.tipFrame(for: corner, geometry: self.geometry).insetBy(dx: -4, dy: -4)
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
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
            if leftUnit.distanceFromCorner(screenPoint: mouse) > CornerRadialUnitController.hoverDismissRadius {
                leftUnit.retract()
            }
        }
        if rightUnit.isExpanded && rightUnit.mode == .hoverLauncher {
            if rightUnit.distanceFromCorner(screenPoint: mouse) > CornerRadialUnitController.hoverDismissRadius {
                rightUnit.retract()
            }
        }
    }
}

/// Permanent 14×14pt non-activating invisible interceptor strictly at the bottom-left and bottom-right
/// corner pixels so clicking the corner executes Express Finder immediately in-app without EVER leaking
/// clicks to macOS Desktop Wallpaper ("Click wallpaper to reveal desktop").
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
        // 0.5% alpha ensures WindowServer routes clicks exclusively to Pliw Notch instead of Desktop wallpaper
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

/// Manages one bottom corner's (Bottom-Left or Bottom-Right) radial quarter-circle fan window & animations.
final class CornerRadialUnitController: ObservableObject {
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

    @Published var expandProgress: CGFloat = 0.0
    @Published var isExpanded: Bool = false
    @Published var mode: CornerBarPresentationMode = .fileDragDrop
    @Published var hoveredZone: DropCatcherZone? = nil
    @Published var absorbingIcon: NSImage? = nil
    @Published var isAbsorbing: Bool = false

    var onDropToShelf: ((NSPasteboard) -> NSImage?)?
    var onDropToAirDrop: ((NSPasteboard) -> NSImage?)?
    var onOpenFinder: ((_ expandShelf: Bool) -> Void)?

    private var window: CornerRadialPanel?
    private var geometry: NotchGeometry
    private var hideWorkItem: DispatchWorkItem?
    private var retractWorkItem: DispatchWorkItem?
    private var lifecycleGeneration: UInt64 = 0

    var panelWindow: NSWindow? { window }

    init(corner: DropCornerPosition, config: PliwNotchConfig, geometry: NotchGeometry, shelfModel: ShelfModel) {
        self.corner = corner
        self.config = config
        self.geometry = geometry
        self.shelfModel = shelfModel
    }

    func updateGeometry(_ newGeometry: NotchGeometry) {
        self.geometry = newGeometry
        if let window = window {
            window.setFrame(computeFanFrame(), display: true)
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
        let gen = lifecycleGeneration
        cancelTimers()

        if mode != newMode {
            mode = newMode
        }

        let panel = ensureWindow()
        panel.ignoresMouseEvents = false
        panel.setFrame(computeFanFrame(), display: true)
        panel.orderFrontRegardless()

        if !isExpanded {
            absorbingIcon = nil
            isAbsorbing = false
            expandProgress = 0.0
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.lifecycleGeneration == gen else { return }
                self.isExpanded = true
                withAnimation(.spring(response: 0.36, dampingFraction: 0.72, blendDuration: 0.08)) {
                    self.expandProgress = 1.0
                }
            }
        }
    }

    func updateHoveredZone(screenMouse: CGPoint) {
        guard mode == .fileDragDrop else { return }
        let z = polarZone(forScreenPoint: screenMouse)
        if hoveredZone != z {
            hoveredZone = z
        }
    }

    func handleDrop(pasteboard: NSPasteboard, zone: DropCatcherZone) -> Bool {
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        cancelTimers()
        hoveredZone = nil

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
        if !isExpanded {
            panel.setFrame(computeFanFrame(), display: true)
            panel.orderFrontRegardless()
            isExpanded = true
            expandProgress = 1.0
        }

        absorbingIcon = icon
        isAbsorbing = false

        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen else { return }
            withAnimation(.easeInOut(duration: 0.24)) {
                self.isAbsorbing = true
            }
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen else { return }
            self.retract()
        }
        retractWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.23, execute: work)
        return true
    }

    func retract() {
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        cancelTimers()
        hoveredZone = nil
        window?.ignoresMouseEvents = true
        isExpanded = false

        withAnimation(.spring(response: 0.26, dampingFraction: 0.86, blendDuration: 0.06)) {
            self.expandProgress = 0.0
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen, !self.isExpanded else { return }
            self.window?.orderOut(nil)
            self.absorbingIcon = nil
            self.isAbsorbing = false
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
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

    private func cancelTimers() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        retractWorkItem?.cancel()
        retractWorkItem = nil
    }

    private func ensureWindow() -> CornerRadialPanel {
        if let existing = window {
            return existing
        }
        let panel = CornerRadialPanel(contentRect: computeFanFrame(), unit: self)
        self.window = panel
        return panel
    }
}

private final class CornerRadialPanel: NSPanel {
    init(contentRect: CGRect, unit: CornerRadialUnitController) {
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
            .ignoresCycle
        ]

        let container = RadialDropHostView(unit: unit)
        let hosting = NSHostingView(
            rootView: RadialCornerFanView(unit: unit, shelfModel: unit.shelfModel)
        )
        hosting.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        self.contentView = container
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class RadialDropHostView: NSView {
    weak var unit: CornerRadialUnitController?

    init(unit: CornerRadialUnitController) {
        self.unit = unit
        super.init(frame: .zero)
        wantsLayer = true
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

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let unit = unit else { return nil }
        let local = convert(point, from: superview)
        let isLeft = (unit.corner == .bottomLeft)
        let dx = isLeft ? max(0, local.x) : max(0, bounds.width - local.x)
        let dy = max(0, local.y)
        let maxHitRadius: CGFloat = (unit.mode == .hoverLauncher) ? 80 : 102
        guard hypot(dx, dy) <= maxHitRadius else { return nil }
        return super.hitTest(point) ?? self
    }

    override func mouseDown(with event: NSEvent) {
        // Clicking anywhere inside the popped-up corner aura in hover mode opens Express Finder directly
        // without leaking the click to macOS Desktop Wallpaper.
        if unit?.mode == .hoverLauncher {
            unit?.onOpenFinder?(false)
        }
    }

    private func zone(for sender: NSDraggingInfo) -> DropCatcherZone {
        let pt = convert(sender.draggingLocation, from: nil)
        let isLeft = (unit?.corner == .bottomLeft)
        let dx = isLeft ? max(0.001, pt.x) : max(0.001, bounds.width - pt.x)
        let dy = max(0, pt.y)
        let angleDeg = Double(atan2(dy, dx) * 180.0 / .pi)
        return (angleDeg >= CornerRadialUnitController.splitMidAngleDeg) ? .shelf : .airDrop
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        unit?.mode = .fileDragDrop
        unit?.hoveredZone = zone(for: sender)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let z = zone(for: sender)
        if unit?.hoveredZone != z {
            unit?.hoveredZone = z
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        unit?.hoveredZone = nil
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let targetZone = zone(for: sender)
        return unit?.handleDrop(pasteboard: sender.draggingPasteboard, zone: targetZone) ?? false
    }
}

/// Animatable polar spiral modifier: makes circular orbs shoot radially outward from `(0, 0)`
/// while swirling along a curved circular arc into position.
private struct PolarCornerSwirlModifier: AnimatableModifier {
    var progress: CGFloat
    let targetRadius: CGFloat
    let targetAngleDeg: Double
    let swirlSweepDeg: Double
    let isLeftCorner: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let clampedOpacity = Double(max(0, min(1, progress * 1.35)))
        let scale = max(0.15, 0.20 + 0.80 * progress)
        let currentRadius = targetRadius * progress
        let currentAngleDeg = (targetAngleDeg - swirlSweepDeg) + (swirlSweepDeg * Double(progress))
        let rad = currentAngleDeg * .pi / 180.0

        let half = CornerRadialUnitController.orbSize / 2
        let rawDX = currentRadius * CGFloat(cos(rad))
        let rawDY = currentRadius * CGFloat(sin(rad))
        let dx = isLeftCorner ? (rawDX - half) : -(rawDX - half)
        let dy = -(rawDY - half)
        let spin = (1.0 - Double(progress)) * (isLeftCorner ? -72.0 : 72.0)

        return content
            .rotationEffect(.degrees(spin))
            .scaleEffect(scale)
            .opacity(clampedOpacity)
            .offset(x: dx, y: dy)
    }
}

private struct CornerQuarterFanShape: Shape {
    let isLeftCorner: Bool
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(
            x: isLeftCorner ? rect.minX : rect.maxX,
            y: rect.maxY
        )
        let r = max(0, radius)
        var path = Path()
        path.move(to: center)
        if isLeftCorner {
            path.addArc(
                center: center,
                radius: r,
                startAngle: .degrees(-90),
                endAngle: .degrees(0),
                clockwise: false
            )
        } else {
            path.addArc(
                center: center,
                radius: r,
                startAngle: .degrees(-180),
                endAngle: .degrees(-90),
                clockwise: false
            )
        }
        path.closeSubpath()
        return path
    }
}

private struct CornerArcGuideTrackShape: Shape {
    let isLeftCorner: Bool
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(
            x: isLeftCorner ? rect.minX : rect.maxX,
            y: rect.maxY
        )
        var path = Path()
        if isLeftCorner {
            path.addArc(
                center: center,
                radius: max(0, radius),
                startAngle: .degrees(-78),
                endAngle: .degrees(-14),
                clockwise: false
            )
        } else {
            path.addArc(
                center: center,
                radius: max(0, radius),
                startAngle: .degrees(-166),
                endAngle: .degrees(-102),
                clockwise: false
            )
        }
        return path
    }
}

private struct RadialCornerFanView: View {
    @ObservedObject var unit: CornerRadialUnitController
    @ObservedObject var shelfModel: ShelfModel

    @State private var isSingleFinderHovered: Bool = false

    private var isLeft: Bool { unit.corner == .bottomLeft }
    private var cornerAlignment: Alignment { isLeft ? .bottomLeading : .bottomTrailing }
    private var auraRadius: CGFloat { unit.mode == .hoverLauncher ? 76 : 96 }

    var body: some View {
        ZStack(alignment: cornerAlignment) {
            CornerQuarterFanShape(
                isLeftCorner: isLeft,
                radius: auraRadius * max(0, unit.expandProgress)
            )
            .fill(
                RadialGradient(
                    colors: [
                        Color.black.opacity(0.60 * Double(max(0, min(1, unit.expandProgress)))),
                        Color.black.opacity(0.24 * Double(max(0, min(1, unit.expandProgress)))),
                        Color.clear
                    ],
                    center: isLeft ? .bottomLeading : .bottomTrailing,
                    startRadius: 4,
                    endRadius: auraRadius
                )
            )

            if unit.mode == .fileDragDrop {
                CornerArcGuideTrackShape(
                    isLeftCorner: isLeft,
                    radius: CornerRadialUnitController.arcRadius * max(0, unit.expandProgress)
                )
                .stroke(
                    Color.white.opacity(0.15 * Double(max(0, min(1, unit.expandProgress)))),
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round)
                )
            }

            if unit.mode == .hoverLauncher {
                singleFinderHoverOrb
            } else {
                fileDragRadialOrbs
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: cornerAlignment)
        .preferredColorScheme(.dark)
    }

    /// Single default Express Finder orb when hovering at the corner (no 2-icon split).
    private var singleFinderHoverOrb: some View {
        Button {
            unit.onOpenFinder?(false)
        } label: {
            circularGlassOrb(
                icon: "folder.fill",
                isActive: isSingleFinderHovered,
                accentColors: [
                    Color(red: 0.42, green: 0.82, blue: 1.0),
                    Color(red: 0.22, green: 0.54, blue: 1.0)
                ],
                glowColor: Color(red: 0.36, green: 0.78, blue: 1.0),
                badgeCount: shelfModel.items.count
            )
        }
        .buttonStyle(.plain)
        .onHover { isOver in
            isSingleFinderHovered = isOver
        }
        .modifier(
            PolarCornerSwirlModifier(
                progress: unit.expandProgress,
                targetRadius: CornerRadialUnitController.singleHoverOrbRadius,
                targetAngleDeg: CornerRadialUnitController.singleHoverOrbAngleDeg,
                swirlSweepDeg: 40,
                isLeftCorner: isLeft
            )
        )
    }

    private var fileDragRadialOrbs: some View {
        ZStack(alignment: cornerAlignment) {
            // UPPER-ARC ORB (68°): Drop Shelf (ฝากไฟล์)
            ZStack {
                if let icon = unit.absorbingIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 30, height: 30)
                        .clipShape(Circle())
                } else {
                    circularGlassOrb(
                        icon: "tray.and.arrow.down.fill",
                        isActive: unit.hoveredZone == .shelf,
                        accentColors: [
                            Color(red: 0.42, green: 0.84, blue: 1.0),
                            Color(red: 0.24, green: 0.56, blue: 1.0)
                        ],
                        glowColor: Color(red: 0.36, green: 0.82, blue: 1.0),
                        badgeCount: 0
                    )
                }
            }
            .frame(
                width: CornerRadialUnitController.orbSize,
                height: CornerRadialUnitController.orbSize
            )
            .modifier(
                PolarCornerSwirlModifier(
                    progress: unit.isAbsorbing ? 0.0 : unit.expandProgress,
                    targetRadius: CornerRadialUnitController.arcRadius,
                    targetAngleDeg: CornerRadialUnitController.upperOrbAngleDeg,
                    swirlSweepDeg: 48,
                    isLeftCorner: isLeft
                )
            )

            // LOWER-ARC ORB (23°): AirDrop
            circularGlassOrb(
                icon: "airplayaudio",
                isActive: unit.hoveredZone == .airDrop,
                accentColors: [
                    Color(red: 0.34, green: 0.92, blue: 0.74),
                    Color(red: 0.18, green: 0.70, blue: 0.98)
                ],
                glowColor: Color(red: 0.30, green: 0.88, blue: 0.82),
                badgeCount: 0
            )
            .modifier(
                PolarCornerSwirlModifier(
                    progress: unit.expandProgress,
                    targetRadius: CornerRadialUnitController.arcRadius,
                    targetAngleDeg: CornerRadialUnitController.lowerOrbAngleDeg,
                    swirlSweepDeg: 34,
                    isLeftCorner: isLeft
                )
            )
        }
    }

    private func circularGlassOrb(
        icon: String,
        isActive: Bool,
        accentColors: [Color],
        glowColor: Color,
        badgeCount: Int
    ) -> some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(isActive ? 0.45 : 0.72)
                Circle()
                    .fill(isActive ? glowColor.opacity(0.28) : Color.white.opacity(0.06))
            }
            .frame(
                width: CornerRadialUnitController.orbSize,
                height: CornerRadialUnitController.orbSize
            )
            .clipShape(Circle())
            .overlay(
                Circle()
                    .strokeBorder(
                        isActive ? glowColor.opacity(0.95) : Color.white.opacity(0.20),
                        lineWidth: isActive ? 1.5 : 1.0
                    )
            )
            .shadow(
                color: isActive ? glowColor.opacity(0.55) : Color.black.opacity(0.38),
                radius: isActive ? 10 : 6,
                x: 0,
                y: 3
            )
            .overlay(
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(colors: accentColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .scaleEffect(isActive ? 1.18 : 1.0)
            )
            .scaleEffect(isActive ? 1.12 : 1.0)

            if badgeCount > 0 {
                Text("\(min(badgeCount, 99))")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(Color.accentColor)
                    .clipShape(Capsule())
                    .offset(x: 2, y: -2)
            }
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isActive)
    }
}
