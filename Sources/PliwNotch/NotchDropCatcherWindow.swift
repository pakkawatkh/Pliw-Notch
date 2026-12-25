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

/// Dual-corner Vertical Quick Dock & Drop Catcher (active on BOTH Bottom-Left and Bottom-Right corners):
/// - Stacked **vertically upward** strictly above the macOS Dock (`visibleFrame.minY + 8`),
///   guaranteeing 0% overlap with Finder (left of Dock) or Trash (right of Dock), and 0% Mission Control.
/// - **Hover at Bottom-Left or Bottom-Right edge:** smoothly slides out a vertical quick-launcher bar
///   to open Express Finder (or Drop Shelf) right at that corner.
/// - **Drag a file anywhere on screen:** smoothly slides out vertical `[Top: Drop Shelf / Bottom: AirDrop]`
///   drop bars on both bottom corners simultaneously.
final class NotchDropCatcherController: ObservableObject {
    let config: PliwNotchConfig
    let leftUnit: CornerVerticalUnitController
    let rightUnit: CornerVerticalUnitController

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
        self.leftUnit = CornerVerticalUnitController(
            corner: .bottomLeft,
            config: config,
            geometry: geometry,
            shelfModel: shelfModel
        )
        self.rightUnit = CornerVerticalUnitController(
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

    /// Slides out BOTH Bottom-Left and Bottom-Right vertical `[Drop Shelf / AirDrop]` bars for an active file drag.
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

    // MARK: - Zero-Blocking Bottom-Left & Bottom-Right Edge Hover Trigger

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
        // Dismiss any expanded hover launcher once the cursor moves comfortably away from it
        if leftUnit.isExpanded && leftUnit.mode == .hoverLauncher {
            let keepAliveRect = leftUnit.computeBarFrame().insetBy(dx: -36, dy: -36)
            if !keepAliveRect.contains(mouse) {
                leftUnit.retract()
            }
        }
        if rightUnit.isExpanded && rightUnit.mode == .hoverLauncher {
            let keepAliveRect = rightUnit.computeBarFrame().insetBy(dx: -36, dy: -36)
            if !keepAliveRect.contains(mouse) {
                rightUnit.retract()
            }
        }

        let detectedCorner = cornerEdgeTriggerHit(at: mouse)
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
            guard self.cornerEdgeTriggerHit(at: currentMouse) == corner else {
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: work)
    }

    /// Slim outer-bezel hover zone at the lower-left and lower-right edges:
    /// avoids the extreme 6×6px bottom corner (macOS Hot Corner) and stays strictly on the
    /// outer 18pt vertical edge so Dock icons (Finder & Trash) are never interfered with.
    private func cornerEdgeTriggerHit(at mouse: CGPoint) -> DropCornerPosition? {
        let minY = geometry.screenFrame.minY + 6
        let maxY = max(geometry.screenFrame.minY + 140, geometry.visibleFrame.minY + 90)
        guard mouse.y >= minY && mouse.y <= maxY else { return nil }

        if mouse.x >= geometry.screenFrame.minX && mouse.x <= geometry.screenFrame.minX + 18 {
            return .bottomLeft
        }
        if mouse.x <= geometry.screenFrame.maxX && mouse.x >= geometry.screenFrame.maxX - 18 {
            return .bottomRight
        }
        return nil
    }
}

/// Manages one side's (Bottom-Left or Bottom-Right) vertical floating bar window & animations.
final class CornerVerticalUnitController: ObservableObject {
    static let barWidth: CGFloat = 52
    static let barHeight: CGFloat = 112
    static let outerPadding: CGFloat = 8
    static let edgeInset: CGFloat = 8

    let corner: DropCornerPosition
    let config: PliwNotchConfig
    let shelfModel: ShelfModel

    @Published var isExpanded: Bool = false
    @Published var mode: CornerBarPresentationMode = .fileDragDrop
    @Published var hoveredZone: DropCatcherZone? = nil
    @Published var absorbingIcon: NSImage? = nil
    @Published var isAbsorbing: Bool = false

    var onDropToShelf: ((NSPasteboard) -> NSImage?)?
    var onDropToAirDrop: ((NSPasteboard) -> NSImage?)?
    var onOpenFinder: ((_ expandShelf: Bool) -> Void)?

    private var window: CornerVerticalPanel?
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
            window.setFrame(computeBarFrame(), display: true)
        }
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
        panel.setFrame(computeBarFrame(), display: true)
        panel.orderFrontRegardless()

        if !isExpanded {
            absorbingIcon = nil
            isAbsorbing = false
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.lifecycleGeneration == gen else { return }
                withAnimation(.spring(response: 0.30, dampingFraction: 0.78, blendDuration: 0.08)) {
                    self.isExpanded = true
                }
            }
        }
    }

    func updateHoveredZone(screenMouse: CGPoint) {
        guard mode == .fileDragDrop else { return }
        let frame = computeBarFrame()
        if frame.contains(screenMouse) {
            // Vertical layout: Top half = Drop Shelf, Bottom half = AirDrop
            let inferred: DropCatcherZone = (screenMouse.y >= frame.midY) ? .shelf : .airDrop
            if hoveredZone != inferred {
                hoveredZone = inferred
            }
        } else if hoveredZone != nil {
            hoveredZone = nil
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
            panel.setFrame(computeBarFrame(), display: true)
            panel.orderFrontRegardless()
            isExpanded = true
        }

        absorbingIcon = icon
        isAbsorbing = false

        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                self.isAbsorbing = true
            }
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen else { return }
            self.retract()
        }
        retractWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
        return true
    }

    func retract() {
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        cancelTimers()
        hoveredZone = nil
        window?.ignoresMouseEvents = true

        withAnimation(.spring(response: 0.24, dampingFraction: 0.88, blendDuration: 0.06)) {
            self.isExpanded = false
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen, !self.isExpanded else { return }
            self.window?.orderOut(nil)
            self.absorbingIcon = nil
            self.isAbsorbing = false
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }

    /// Positioned strictly above `visibleFrame.minY` (above the macOS Dock) along the left or right edge,
    /// so Finder (left of Dock) and Trash (right of Dock) are NEVER covered!
    func computeBarFrame() -> CGRect {
        let totalWidth = Self.barWidth + (Self.outerPadding * 2)
        let totalHeight = Self.barHeight + (Self.outerPadding * 2)
        let x: CGFloat
        switch corner {
        case .bottomLeft:
            x = geometry.visibleFrame.minX + Self.edgeInset - Self.outerPadding
        case .bottomRight:
            x = geometry.visibleFrame.maxX - Self.barWidth - Self.edgeInset - Self.outerPadding
        }
        let y = max(geometry.screenFrame.minY + 18, geometry.visibleFrame.minY + 8) - Self.outerPadding
        return CGRect(x: x, y: y, width: totalWidth, height: totalHeight)
    }

    private func cancelTimers() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        retractWorkItem?.cancel()
        retractWorkItem = nil
    }

    private func ensureWindow() -> CornerVerticalPanel {
        if let existing = window {
            return existing
        }
        let panel = CornerVerticalPanel(contentRect: computeBarFrame(), unit: self)
        self.window = panel
        return panel
    }
}

private final class CornerVerticalPanel: NSPanel {
    init(contentRect: CGRect, unit: CornerVerticalUnitController) {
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

        let container = VerticalDropHostView(unit: unit)
        let hosting = NSHostingView(
            rootView: VerticalCornerCapsuleView(unit: unit, shelfModel: unit.shelfModel)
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

private final class VerticalDropHostView: NSView {
    weak var unit: CornerVerticalUnitController?

    init(unit: CornerVerticalUnitController) {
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

    /// Vertical split: Top half (`pt.y >= bounds.midY`) = Drop Shelf, Bottom half = AirDrop.
    private func zone(for sender: NSDraggingInfo) -> DropCatcherZone {
        let pt = convert(sender.draggingLocation, from: nil)
        return pt.y >= bounds.midY ? .shelf : .airDrop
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

/// Vertical icon-only capsule on the left or right bottom corner above the Dock:
/// - In `.hoverLauncher` mode: Top = Express Finder button, Bottom = Drop Shelf quick button (with item badge).
/// - In `.fileDragDrop` mode: Top = Drop Shelf drop target, Bottom = AirDrop drop target.
private struct VerticalCornerCapsuleView: View {
    @ObservedObject var unit: CornerVerticalUnitController
    @ObservedObject var shelfModel: ShelfModel

    @State private var hoveredButtonIndex: Int? = nil

    private var slideOffsetX: CGFloat {
        guard !unit.isExpanded else { return 0 }
        return unit.corner == .bottomLeft ? -34 : 34
    }

    private var scaleAnchor: UnitPoint {
        unit.corner == .bottomLeft ? .leading : .trailing
    }

    var body: some View {
        ZStack {
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(0.66)
            }
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .shadow(
                color: Color.black.opacity(unit.isExpanded ? 0.36 : 0.0),
                radius: 10,
                x: 0,
                y: 4
            )
            .overlay(
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(unit.hoveredZone != nil ? 0.30 : 0.18),
                                Color.white.opacity(0.09)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )

            if unit.mode == .hoverLauncher {
                hoverLauncherStack
            } else {
                fileDragVerticalStack
            }
        }
        .frame(
            width: CornerVerticalUnitController.barWidth,
            height: CornerVerticalUnitController.barHeight
        )
        .scaleEffect(unit.isExpanded ? 1.0 : 0.85, anchor: scaleAnchor)
        .offset(x: slideOffsetX)
        .opacity(unit.isExpanded ? 1.0 : 0.0)
        .padding(CornerVerticalUnitController.outerPadding)
        .preferredColorScheme(.dark)
    }

    private var hoverLauncherStack: some View {
        VStack(spacing: 5) {
            // Top Button: Open Express Finder at this corner
            Button {
                unit.onOpenFinder?(false)
            } label: {
                verticalIconCell(
                    icon: "folder.fill",
                    isActive: hoveredButtonIndex == 0,
                    accentColors: [
                        Color(red: 0.40, green: 0.80, blue: 1.0),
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

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 24, height: 1)

            // Bottom Button: Open Drop Shelf at this corner
            Button {
                unit.onOpenFinder?(true)
            } label: {
                verticalIconCell(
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
        }
        .padding(5)
    }

    private var fileDragVerticalStack: some View {
        VStack(spacing: 5) {
            // TOP POCKET: Drop Shelf
            ZStack {
                if let icon = unit.absorbingIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 26, height: 26)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .scaleEffect(unit.isAbsorbing ? 0.22 : 1.0)
                        .opacity(unit.isAbsorbing ? 0.0 : 1.0)
                } else {
                    verticalIconCell(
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

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 24, height: 1)

            // BOTTOM POCKET: AirDrop
            verticalIconCell(
                icon: "airplayaudio",
                isActive: unit.hoveredZone == .airDrop,
                accentColors: [
                    Color(red: 0.34, green: 0.92, blue: 0.74),
                    Color(red: 0.18, green: 0.70, blue: 0.98)
                ],
                glowColor: Color(red: 0.30, green: 0.88, blue: 0.82),
                badgeCount: 0
            )
        }
        .padding(5)
    }

    private func verticalIconCell(
        icon: String,
        isActive: Bool,
        accentColors: [Color],
        glowColor: Color,
        badgeCount: Int
    ) -> some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isActive ? glowColor.opacity(0.24) : Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isActive ? glowColor.opacity(0.88) : Color.clear,
                                lineWidth: 1.2
                            )
                    )

                Image(systemName: icon)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(colors: accentColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .scaleEffect(isActive ? 1.16 : 1.0)
                    .shadow(color: isActive ? glowColor.opacity(0.55) : .clear, radius: 6, x: 0, y: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if badgeCount > 0 {
                Text("\(min(badgeCount, 99))")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.accentColor)
                    .clipShape(Capsule())
                    .padding(2)
            }
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isActive)
    }
}
