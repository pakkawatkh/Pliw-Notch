import AppKit
import PliwNotchCore
import SwiftUI

enum DropCatcherZone: Equatable {
    case shelf
    case airDrop
}

/// Horizontal Notch Wings Drop Catcher that smoothly expands LEFT and RIGHT out from the
/// sides of the MacBook camera notch whenever a file drag starts anywhere on screen:
/// - Left Wing (left of notch): Drop Shelf (saves item + horizontal whoosh-into-notch animation)
/// - Right Wing (right of notch): AirDrop (immediately launches native macOS AirDrop)
final class NotchDropCatcherController: ObservableObject {
    @Published var isExpanded: Bool = false
    @Published var hoveredZone: DropCatcherZone? = nil
    @Published var absorbingIcon: NSImage? = nil
    @Published var isAbsorbing: Bool = false
    @Published var centerGapWidth: CGFloat = 200
    @Published var wingHeight: CGFloat = 40

    static let wingWidth: CGFloat = 68
    static let horizontalPad: CGFloat = 14
    static let bottomPad: CGFloat = 12
    static let topEarRadius: CGFloat = 6

    let config: PliwNotchConfig
    var onDropToShelf: ((NSPasteboard) -> NSImage?)?
    var onDropToAirDrop: ((NSPasteboard) -> NSImage?)?

    private var window: NotchDropCatcherPanel?
    private var geometry: NotchGeometry
    private var retractWorkItem: DispatchWorkItem?
    private var hideWorkItem: DispatchWorkItem?
    private var dragWatchdogTimer: Timer?
    private var lifecycleGeneration: UInt64 = 0

    var panelWindow: NSWindow? { window }

    init(config: PliwNotchConfig, geometry: NotchGeometry) {
        self.config = config
        self.geometry = geometry
        self.centerGapWidth = Self.computeCenterGap(for: geometry)
        self.wingHeight = Self.computeWingHeight(for: geometry)
    }

    deinit {
        cancelTimers()
    }

    private static func computeCenterGap(for geometry: NotchGeometry) -> CGFloat {
        geometry.hasHardwareNotch ? geometry.notchRect.width : 14
    }

    private static func computeWingHeight(for geometry: NotchGeometry) -> CGFloat {
        max(geometry.notchRect.height, 40)
    }

    func updateGeometry(_ newGeometry: NotchGeometry) {
        self.geometry = newGeometry
        self.centerGapWidth = Self.computeCenterGap(for: newGeometry)
        self.wingHeight = Self.computeWingHeight(for: newGeometry)
        if let window = window {
            window.setFrame(computeCatcherFrame(), display: true)
        }
    }

    /// Expands the Left & Right Notch Wings horizontally from the sides of the notch
    /// and keeps them open for the duration of the active drag session.
    func showForDrag() {
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        cancelTimers()

        let panel = ensureWindow()
        let targetFrame = computeCatcherFrame()
        panel.ignoresMouseEvents = false
        panel.setFrame(targetFrame, display: true)
        panel.orderFrontRegardless()

        updateHoveredZoneFromScreenCursor()
        startDragWatchdogIfNeeded()

        if !isExpanded {
            absorbingIcon = nil
            isAbsorbing = false
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.lifecycleGeneration == gen else { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.78, blendDuration: 0.10)) {
                    self.isExpanded = true
                }
            }
        }
    }

    /// Called when cursor leaves the notch/wing bounds during a drag:
    /// clears wing highlight while keeping the wings open as long as the user is still holding the drag,
    /// or retracts cleanly once the mouse button is released.
    func scheduleRetractIfNotHovering(delay: TimeInterval = 0.12) {
        retractWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.isAbsorbing else { return }
            let isLeftMouseDown = (NSEvent.pressedMouseButtons & 1) != 0
            if isLeftMouseDown {
                self.updateHoveredZoneFromScreenCursor()
                return
            }
            self.retract()
        }
        retractWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Handles a drop into either the Left Wing (Shelf) or Right Wing (AirDrop).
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

        // For Left Wing (Drop Shelf), play a horizontal slide-into-center-notch absorption animation
        let panel = ensureWindow()
        panel.ignoresMouseEvents = true
        if !isExpanded {
            panel.setFrame(computeCatcherFrame(), display: true)
            panel.orderFrontRegardless()
            isExpanded = true
        }

        absorbingIcon = icon
        isAbsorbing = false

        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen else { return }
            withAnimation(.easeInOut(duration: 0.24)) {
                self.isAbsorbing = true
            }
        }

        let retractWork = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen else { return }
            self.retract()
        }
        retractWorkItem = retractWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: retractWork)
        return true
    }

    func retract() {
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        cancelTimers()
        hoveredZone = nil
        window?.ignoresMouseEvents = true

        withAnimation(.spring(response: 0.28, dampingFraction: 0.88, blendDuration: 0.08)) {
            self.isExpanded = false
        }
        let hideWork = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen, !self.isExpanded else { return }
            self.window?.orderOut(nil)
            self.absorbingIcon = nil
            self.isAbsorbing = false
        }
        hideWorkItem = hideWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34, execute: hideWork)
    }

    private func updateHoveredZoneFromScreenCursor() {
        let mouse = NSEvent.mouseLocation
        let activeRect = computeActiveCapsuleScreenRect()
        if activeRect.contains(mouse) {
            let inferred: DropCatcherZone = mouse.x < activeRect.midX ? .shelf : .airDrop
            if hoveredZone != inferred {
                hoveredZone = inferred
            }
        } else if hoveredZone != nil {
            hoveredZone = nil
        }
    }

    private func startDragWatchdogIfNeeded() {
        guard dragWatchdogTimer == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] t in
            guard let self = self else {
                t.invalidate()
                return
            }
            guard !self.isAbsorbing else { return }
            let isLeftMouseDown = (NSEvent.pressedMouseButtons & 1) != 0
            if !isLeftMouseDown {
                self.retract()
                return
            }
            self.updateHoveredZoneFromScreenCursor()
        }
        RunLoop.main.add(timer, forMode: .common)
        dragWatchdogTimer = timer
    }

    private func cancelTimers() {
        retractWorkItem?.cancel()
        retractWorkItem = nil
        hideWorkItem?.cancel()
        hideWorkItem = nil
        dragWatchdogTimer?.invalidate()
        dragWatchdogTimer = nil
    }

    func computeCatcherFrame() -> CGRect {
        let gap = Self.computeCenterGap(for: geometry)
        let h = Self.computeWingHeight(for: geometry)
        let totalWidth = gap + (Self.wingWidth * 2) + (Self.horizontalPad * 2)
        let totalHeight = h + Self.bottomPad
        let x = geometry.notchRect.midX - (totalWidth / 2)
        let y = geometry.screenFrame.maxY - totalHeight
        return CGRect(x: x, y: y, width: totalWidth, height: totalHeight)
    }

    private func computeActiveCapsuleScreenRect() -> CGRect {
        let frame = computeCatcherFrame()
        return CGRect(
            x: frame.minX + Self.horizontalPad,
            y: frame.minY + Self.bottomPad - 4,
            width: frame.width - (Self.horizontalPad * 2),
            height: frame.height - Self.bottomPad + 4
        )
    }

    private func ensureWindow() -> NotchDropCatcherPanel {
        if let existing = window {
            return existing
        }
        let frame = computeCatcherFrame()
        let panel = NotchDropCatcherPanel(contentRect: frame, controller: self)
        self.window = panel
        return panel
    }
}

private final class NotchDropCatcherPanel: NSPanel {
    init(contentRect: CGRect, controller: NotchDropCatcherController) {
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

        let container = DropCatcherHostView(controller: controller)
        let hosting = NSHostingView(rootView: NotchWingsDropView(controller: controller, config: controller.config))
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

private final class DropCatcherHostView: NSView {
    weak var controller: NotchDropCatcherController?

    init(controller: NotchDropCatcherController) {
        self.controller = controller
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

    private func zone(for sender: NSDraggingInfo) -> DropCatcherZone {
        let pt = convert(sender.draggingLocation, from: nil)
        return pt.x < bounds.midX ? .shelf : .airDrop
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        controller?.hoveredZone = zone(for: sender)
        controller?.showForDrag()
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let z = zone(for: sender)
        if controller?.hoveredZone != z {
            controller?.hoveredZone = z
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        controller?.hoveredZone = nil
        controller?.scheduleRetractIfNotHovering()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let targetZone = zone(for: sender)
        return controller?.handleDrop(pasteboard: sender.draggingPasteboard, zone: targetZone) ?? false
    }
}

/// Sleek pitch-black icon-only horizontal Notch Wings flanking the left and right sides of the
/// hardware notch: Left Wing = Drop Shelf icon, Center = Hardware Camera Notch, Right Wing = AirDrop icon.
/// Animates true geometric capsule width so corner radii stay crisp and undistorted at every frame.
private struct NotchWingsDropView: View {
    @ObservedObject var controller: NotchDropCatcherController
    @ObservedObject var config: PliwNotchConfig

    private var fullBodyWidth: CGFloat {
        controller.centerGapWidth + (NotchDropCatcherController.wingWidth * 2)
    }

    private var currentCapsuleWidth: CGFloat {
        let earExtra = NotchDropCatcherController.topEarRadius * 2
        return (controller.isExpanded ? fullBodyWidth : controller.centerGapWidth) + earExtra
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                NotchWingsCapsuleShape(
                    topEarRadius: NotchDropCatcherController.topEarRadius,
                    bottomRadius: 13
                )
                .fill(Color.black)
                .shadow(
                    color: Color.black.opacity(controller.isExpanded ? 0.34 : 0.0),
                    radius: 8,
                    x: 0,
                    y: 4
                )
                .overlay(
                    NotchWingsCapsuleShape(
                        topEarRadius: NotchDropCatcherController.topEarRadius,
                        bottomRadius: 13
                    )
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.clear,
                                Color.white.opacity(controller.hoveredZone != nil ? 0.22 : 0.11)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.9
                    )
                )

                HStack(spacing: 0) {
                    // LEFT WING: Drop Shelf (icon only)
                    ZStack {
                        if let icon = controller.absorbingIcon {
                            Image(nsImage: icon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 24, height: 24)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .scaleEffect(controller.isAbsorbing ? 0.18 : 1.0)
                                .offset(x: controller.isAbsorbing ? (NotchDropCatcherController.wingWidth * 0.72) : 0)
                                .opacity(controller.isAbsorbing ? 0.0 : 1.0)
                        } else {
                            wingIconPocket(
                                icon: "tray.and.arrow.down.fill",
                                isActive: controller.hoveredZone == .shelf,
                                accentColors: [
                                    Color(red: 0.42, green: 0.84, blue: 1.0),
                                    Color(red: 0.24, green: 0.56, blue: 1.0)
                                ],
                                glowColor: Color(red: 0.36, green: 0.82, blue: 1.0)
                            )
                        }
                    }
                    .frame(width: NotchDropCatcherController.wingWidth)
                    .padding(.leading, 6)
                    .padding(.trailing, 4)
                    .padding(.vertical, 5)
                    .scaleEffect(controller.isExpanded ? 1.0 : 0.72)
                    .offset(x: controller.isExpanded ? 0 : 14)
                    .opacity(controller.isExpanded ? 1.0 : 0.0)

                    // CENTER GAP: Exact Hardware Camera Notch Width
                    Color.clear
                        .frame(width: max(0, controller.centerGapWidth - 8))

                    // RIGHT WING: AirDrop (icon only)
                    wingIconPocket(
                        icon: "airplayaudio",
                        isActive: controller.hoveredZone == .airDrop,
                        accentColors: [
                            Color(red: 0.34, green: 0.92, blue: 0.74),
                            Color(red: 0.18, green: 0.70, blue: 0.98)
                        ],
                        glowColor: Color(red: 0.30, green: 0.88, blue: 0.82)
                    )
                    .frame(width: NotchDropCatcherController.wingWidth)
                    .padding(.leading, 4)
                    .padding(.trailing, 6)
                    .padding(.vertical, 5)
                    .scaleEffect(controller.isExpanded ? 1.0 : 0.72)
                    .offset(x: controller.isExpanded ? 0 : -14)
                    .opacity(controller.isExpanded ? 1.0 : 0.0)
                }
                .frame(width: fullBodyWidth, height: controller.wingHeight)
                .mask(
                    NotchWingsCapsuleShape(
                        topEarRadius: NotchDropCatcherController.topEarRadius,
                        bottomRadius: 13
                    )
                    .frame(width: currentCapsuleWidth, height: controller.wingHeight)
                )
            }
            .frame(width: currentCapsuleWidth, height: controller.wingHeight)
            .opacity(controller.isExpanded ? 1.0 : 0.0)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.bottom, NotchDropCatcherController.bottomPad)
    }

    private func wingIconPocket(
        icon: String,
        isActive: Bool,
        accentColors: [Color],
        glowColor: Color
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isActive ? glowColor.opacity(0.24) : Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                            isActive ? glowColor.opacity(0.85) : Color.white.opacity(0.10),
                            lineWidth: isActive ? 1.2 : 0.7
                        )
                )

            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(
                    LinearGradient(colors: accentColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .scaleEffect(isActive ? 1.18 : 1.0)
                .shadow(color: isActive ? glowColor.opacity(0.55) : .clear, radius: 6, x: 0, y: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.24, dampingFraction: 0.74), value: isActive)
    }
}

/// Horizontal top-anchored notch wing capsule with concave top-ear curves at the screen's top edge
/// and smooth rounded bottom corners.
private struct NotchWingsCapsuleShape: InsettableShape {
    var topEarRadius: CGFloat
    var bottomRadius: CGFloat
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let earR = min(topEarRadius, r.width / 8, r.height / 3)
        let bodyLeft = r.minX + earR
        let bodyRight = r.maxX - earR
        let br = min(bottomRadius, max(0, (bodyRight - bodyLeft) / 2), max(0, r.height - earR))

        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        if earR > 0.4 {
            path.addQuadCurve(
                to: CGPoint(x: bodyLeft, y: r.minY + earR),
                control: CGPoint(x: bodyLeft, y: r.minY)
            )
        } else {
            path.addLine(to: CGPoint(x: bodyLeft, y: r.minY))
        }
        path.addLine(to: CGPoint(x: bodyLeft, y: r.maxY - br))
        path.addQuadCurve(
            to: CGPoint(x: bodyLeft + br, y: r.maxY),
            control: CGPoint(x: bodyLeft, y: r.maxY)
        )
        path.addLine(to: CGPoint(x: bodyRight - br, y: r.maxY))
        path.addQuadCurve(
            to: CGPoint(x: bodyRight, y: r.maxY - br),
            control: CGPoint(x: bodyRight, y: r.maxY)
        )
        path.addLine(to: CGPoint(x: bodyRight, y: r.minY + earR))
        if earR > 0.4 {
            path.addQuadCurve(
                to: CGPoint(x: r.maxX, y: r.minY),
                control: CGPoint(x: bodyRight, y: r.minY)
            )
        } else {
            path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        }
        path.closeSubpath()
        return path
    }
}
