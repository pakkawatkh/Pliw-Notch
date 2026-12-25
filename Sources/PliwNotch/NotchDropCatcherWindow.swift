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

/// Dual-corner Radial Quarter-Circle Fan Launcher & File-Drag Drop Catcher
/// anchored directly at BOTH the true Bottom-Left and Bottom-Right screen corners:
/// - **File Drag Anywhere on Screen:** Circular icon-only orbs (Drop Shelf & AirDrop) shoot out
///   from both bottom corners simultaneously, swirling along a curved 90° quarter-circle arc
///   beside the Dock (0% overlap with Finder or Trash, 0% top-edge Mission Control).
/// - **Exact Corner Cursor Touch (no drag):** Moving the mouse right to touch either bottom corner tip
///   fans out circular quick-launch orbs for Express Finder and Drop Shelf.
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
    private var dragWatchdogTimer: Timer?
    private var hoverHoldWorkItem: DispatchWorkItem?
    private var pendingHoverCorner: DropCornerPosition?
    private var globalHoverMonitor: Any?
    private var localHoverMonitor: Any?
    private var isDragModeActive: Bool = false

    var activeWindows: [NSWindow] {
        [leftUnit.panelWindow, rightUnit.panelWindow].compactMap { $0 }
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
        startCornerHoverMonitors()
    }

    deinit {
        stopCornerHoverMonitors()
        dragWatchdogTimer?.invalidate()
        hoverHoldWorkItem?.cancel()
    }

    func updateGeometry(_ newGeometry: NotchGeometry) {
        self.geometry = newGeometry
        leftUnit.updateGeometry(newGeometry)
        rightUnit.updateGeometry(newGeometry)
    }

    /// Immediately shoots out BOTH Bottom-Left and Bottom-Right radial corner arcs for an active file drag.
    func showForDrag() {
        hoverHoldWorkItem?.cancel()
        hoverHoldWorkItem = nil
        pendingHoverCorner = nil
        isDragModeActive = true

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

        let targetUnit = (corner == .bottomLeft) ? leftUnit : rightUnit
        let otherUnit = (corner == .bottomLeft) ? rightUnit : leftUnit
        otherUnit.retract()
        return targetUnit.handleDrop(pasteboard: pasteboard, zone: zone)
    }

    func retract() {
        hoverHoldWorkItem?.cancel()
        hoverHoldWorkItem = nil
        pendingHoverCorner = nil
        dragWatchdogTimer?.invalidate()
        dragWatchdogTimer = nil
        isDragModeActive = false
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

    // MARK: - Exact Bottom-Corner Touch Trigger (for Express Finder Launcher)

    private func startCornerHoverMonitors() {
        if globalHoverMonitor == nil {
            globalHoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
                self?.evaluateCornerHover()
            }
        }
        if localHoverMonitor == nil {
            localHoverMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
                self?.evaluateCornerHover()
                return event
            }
        }
    }

    private func stopCornerHoverMonitors() {
        if let monitor = globalHoverMonitor {
            NSEvent.removeMonitor(monitor)
            globalHoverMonitor = nil
        }
        if let monitor = localHoverMonitor {
            NSEvent.removeMonitor(monitor)
            localHoverMonitor = nil
        }
    }

    private func evaluateCornerHover() {
        guard !isDragModeActive else { return }
        guard (NSEvent.pressedMouseButtons & 1) == 0 else { return }

        if isPanelOpenProvider?() == true {
            if leftUnit.isExpanded || rightUnit.isExpanded {
                leftUnit.retract()
                rightUnit.retract()
            }
            return
        }

        guard geometry.hasHardwareNotch || config.enableOnExternalDisplays else { return }

        let mouse = NSEvent.mouseLocation
        // Dismiss expanded hover radial fan once the cursor moves outside its quarter-circle radius
        if leftUnit.isExpanded && leftUnit.mode == .hoverLauncher {
            if leftUnit.distanceFromCorner(screenPoint: mouse) > CornerRadialUnitController.dismissRadius {
                leftUnit.retract()
            }
        }
        if rightUnit.isExpanded && rightUnit.mode == .hoverLauncher {
            if rightUnit.distanceFromCorner(screenPoint: mouse) > CornerRadialUnitController.dismissRadius {
                rightUnit.retract()
            }
        }

        let detectedCorner = exactCornerTipHit(at: mouse)
        guard let corner = detectedCorner else {
            hoverHoldWorkItem?.cancel()
            hoverHoldWorkItem = nil
            pendingHoverCorner = nil
            return
        }

        let unit = (corner == .bottomLeft) ? leftUnit : rightUnit
        if unit.isExpanded && unit.mode == .hoverLauncher {
            return
        }
        guard pendingHoverCorner != corner else { return }

        hoverHoldWorkItem?.cancel()
        pendingHoverCorner = corner
        let work = DispatchWorkItem { [weak self] in
            guard let self = self,
                  !self.isDragModeActive,
                  (NSEvent.pressedMouseButtons & 1) == 0,
                  self.isPanelOpenProvider?() != true else { return }
            let currentMouse = NSEvent.mouseLocation
            guard self.exactCornerTipHit(at: currentMouse) == corner else {
                self.pendingHoverCorner = nil
                return
            }
            self.pendingHoverCorner = nil
            if corner == .bottomLeft {
                self.rightUnit.retract()
                self.leftUnit.show(mode: .hoverLauncher)
            } else {
                self.leftUnit.retract()
                self.rightUnit.show(mode: .hoverLauncher)
            }
        }
        hoverHoldWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07, execute: work)
    }

    /// Requires moving the cursor right up to touch the exact bottom-left or bottom-right corner tip (10×10pt)
    /// when opening the quick launcher without an active file drag.
    private func exactCornerTipHit(at mouse: CGPoint) -> DropCornerPosition? {
        let tipSize: CGFloat = 10
        guard mouse.y >= geometry.screenFrame.minY &&
              mouse.y <= geometry.screenFrame.minY + tipSize else {
            return nil
        }

        if mouse.x >= geometry.screenFrame.minX &&
           mouse.x <= geometry.screenFrame.minX + tipSize {
            return .bottomLeft
        }
        if mouse.x <= geometry.screenFrame.maxX &&
           mouse.x >= geometry.screenFrame.maxX - tipSize {
            return .bottomRight
        }
        return nil
    }
}

/// Manages one bottom corner's (Bottom-Left or Bottom-Right) radial quarter-circle fan window & animations.
final class CornerRadialUnitController: ObservableObject {
    /// Window stays compact (104×108pt) right at the true screen corner so it never overlaps
    /// Finder (left of Dock) or Trash (right of Dock).
    static let windowWidth: CGFloat = 104
    static let windowHeight: CGFloat = 108
    static let arcRadius: CGFloat = 68
    static let orbSize: CGFloat = 44
    static let upperOrbAngleDeg: Double = 68.0
    static let lowerOrbAngleDeg: Double = 23.0
    static let splitMidAngleDeg: Double = 45.5
    static let dismissRadius: CGFloat = 126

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

    /// Polar hit-test around the corner origin:
    /// Upper arc (`angle >= 45.5°`) = `.shelf`, Lower arc (`angle < 45.5°`) = `.airDrop`.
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
                withAnimation(.spring(response: 0.38, dampingFraction: 0.70, blendDuration: 0.08)) {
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

        withAnimation(.spring(response: 0.28, dampingFraction: 0.86, blendDuration: 0.06)) {
            self.expandProgress = 0.0
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen, !self.isExpanded else { return }
            self.window?.orderOut(nil)
            self.absorbingIcon = nil
            self.isAbsorbing = false
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: work)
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

/// Animatable polar spiral modifier: makes each circular orb genuinely shoot radially outward
/// from the exact bottom corner `(0, 0)` while swirling along a curved circular arc into place.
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
        // Negative y moves upward from the bottom corner in SwiftUI coordinates
        let dy = -(rawDY - half)
        let spin = (1.0 - Double(progress)) * (isLeftCorner ? -72.0 : 72.0)

        return content
            .rotationEffect(.degrees(spin))
            .scaleEffect(scale)
            .opacity(clampedOpacity)
            .offset(x: dx, y: dy)
    }
}

/// Quarter-circle frosted fan backdrop + glowing arc guide centered right at the screen corner.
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

/// Radial quarter-circle fan view anchored at the bottom-left or bottom-right corner.
private struct RadialCornerFanView: View {
    @ObservedObject var unit: CornerRadialUnitController
    @ObservedObject var shelfModel: ShelfModel

    @State private var hoveredButtonIndex: Int? = nil

    private var isLeft: Bool { unit.corner == .bottomLeft }
    private var cornerAlignment: Alignment { isLeft ? .bottomLeading : .bottomTrailing }

    var body: some View {
        ZStack(alignment: cornerAlignment) {
            // Soft translucent quarter-circle aura fanning out from the corner
            CornerQuarterFanShape(
                isLeftCorner: isLeft,
                radius: 96 * max(0, unit.expandProgress)
            )
            .fill(
                RadialGradient(
                    colors: [
                        Color.black.opacity(0.62 * Double(max(0, min(1, unit.expandProgress)))),
                        Color.black.opacity(0.26 * Double(max(0, min(1, unit.expandProgress)))),
                        Color.clear
                    ],
                    center: isLeft ? .bottomLeading : .bottomTrailing,
                    startRadius: 4,
                    endRadius: 96
                )
            )

            // Delicate curved circular arc guide connecting the two orbs
            CornerArcGuideTrackShape(
                isLeftCorner: isLeft,
                radius: CornerRadialUnitController.arcRadius * max(0, unit.expandProgress)
            )
            .stroke(
                Color.white.opacity(0.15 * Double(max(0, min(1, unit.expandProgress)))),
                style: StrokeStyle(lineWidth: 1.2, lineCap: .round)
            )

            if unit.mode == .hoverLauncher {
                hoverLauncherRadialOrbs
            } else {
                fileDragRadialOrbs
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: cornerAlignment)
        .preferredColorScheme(.dark)
    }

    private var hoverLauncherRadialOrbs: some View {
        ZStack(alignment: cornerAlignment) {
            // Upper-Arc Orb: Express Finder
            Button {
                unit.onOpenFinder?(false)
            } label: {
                circularGlassOrb(
                    icon: "folder.fill",
                    isActive: hoveredButtonIndex == 0,
                    accentColors: [
                        Color(red: 0.42, green: 0.82, blue: 1.0),
                        Color(red: 0.22, green: 0.54, blue: 1.0)
                    ],
                    glowColor: Color(red: 0.36, green: 0.78, blue: 1.0),
                    badgeCount: 0
                )
            }
            .buttonStyle(.plain)
            .onHover { isOver in
                hoveredButtonIndex = isOver ? 0 : (hoveredButtonIndex == 0 ? nil : hoveredButtonIndex)
            }
            .modifier(
                PolarCornerSwirlModifier(
                    progress: unit.expandProgress,
                    targetRadius: CornerRadialUnitController.arcRadius,
                    targetAngleDeg: CornerRadialUnitController.upperOrbAngleDeg,
                    swirlSweepDeg: 46,
                    isLeftCorner: isLeft
                )
            )

            // Lower-Arc Orb: Drop Shelf
            Button {
                unit.onOpenFinder?(true)
            } label: {
                circularGlassOrb(
                    icon: "tray.and.arrow.down.fill",
                    isActive: hoveredButtonIndex == 1,
                    accentColors: [
                        Color(red: 0.36, green: 0.90, blue: 0.78),
                        Color(red: 0.22, green: 0.68, blue: 0.98)
                    ],
                    glowColor: Color(red: 0.32, green: 0.86, blue: 0.84),
                    badgeCount: shelfModel.items.count
                )
            }
            .buttonStyle(.plain)
            .onHover { isOver in
                hoveredButtonIndex = isOver ? 1 : (hoveredButtonIndex == 1 ? nil : hoveredButtonIndex)
            }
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
