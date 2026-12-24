import AppKit
import PliwNotchCore
import SwiftUI

enum DropCatcherZone: Equatable {
    case shelf
    case airDrop
}

/// Dedicated pitch-black Dynamic Island Drop Catcher panel that seamlessly morphs out
/// from beneath the MacBook camera notch whenever a dragged item approaches, presenting
/// TWO side-by-side icon-only pockets:
/// - Left: Drop Shelf (saves item + plays pure whoosh-into-notch animation)
/// - Right: AirDrop (immediately launches native macOS AirDrop with the dropped item)
final class NotchDropCatcherController: ObservableObject {
    @Published var isExpanded: Bool = false
    @Published var hoveredZone: DropCatcherZone? = nil
    @Published var absorbingIcon: NSImage? = nil
    @Published var isAbsorbing: Bool = false
    @Published var notchWidth: CGFloat = 200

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

    private let catcherWidth: CGFloat = 310
    private let catcherHeight: CGFloat = 94

    init(config: PliwNotchConfig, geometry: NotchGeometry) {
        self.config = config
        self.geometry = geometry
        self.notchWidth = geometry.notchRect.width
    }

    deinit {
        cancelTimers()
    }

    func updateGeometry(_ newGeometry: NotchGeometry) {
        self.geometry = newGeometry
        self.notchWidth = newGeometry.notchRect.width
        if let window = window {
            window.setFrame(computeCatcherFrame(), display: true)
        }
    }

    /// Morphs the Dynamic Island Drop Catcher smoothly out from the notch.
    func showForDrag() {
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        cancelTimers()
        let panel = ensureWindow()
        let targetFrame = computeCatcherFrame()
        panel.ignoresMouseEvents = false
        panel.setFrame(targetFrame, display: true)
        panel.orderFrontRegardless()

        let mouse = NSEvent.mouseLocation
        if targetFrame.insetBy(dx: -16, dy: -16).contains(mouse) {
            let inferredZone: DropCatcherZone = mouse.x < targetFrame.midX ? .shelf : .airDrop
            if hoveredZone != inferredZone {
                hoveredZone = inferredZone
            }
        }

        startDragWatchdogIfNeeded()

        if !isExpanded {
            absorbingIcon = nil
            isAbsorbing = false
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.lifecycleGeneration == gen else { return }
                withAnimation(.spring(response: 0.28, dampingFraction: 0.76, blendDuration: 0.08)) {
                    self.isExpanded = true
                }
            }
        }
    }

    /// Schedules a gentle retraction if the user drags away without dropping.
    func scheduleRetractIfNotHovering(delay: TimeInterval = 0.24) {
        retractWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.isAbsorbing else { return }
            let isLeftMouseDown = (NSEvent.pressedMouseButtons & 1) != 0
            let catcherBounds = self.computeCatcherFrame().insetBy(dx: -16, dy: -16)
            let mouse = NSEvent.mouseLocation
            if isLeftMouseDown && catcherBounds.contains(mouse) {
                let z: DropCatcherZone = mouse.x < catcherBounds.midX ? .shelf : .airDrop
                if self.hoveredZone != z {
                    self.hoveredZone = z
                }
                return
            }
            guard self.hoveredZone == nil || !isLeftMouseDown else { return }
            self.retract()
        }
        retractWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Handles a drop into either the Left (Shelf) or Right (AirDrop) pocket.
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
            // For AirDrop, retract immediately so Apple's AirDrop sheet takes the stage cleanly
            retract()
            return true
        }

        // For Drop Shelf, play the pure upward whoosh-into-notch animation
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
            withAnimation(.easeIn(duration: 0.26)) {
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
        // Immediately become click-through so retracting animation never steals clicks from notch or browser tabs!
        window?.ignoresMouseEvents = true
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            self.isExpanded = false
        }
        let hideWork = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen, !self.isExpanded else { return }
            self.window?.orderOut(nil)
            self.absorbingIcon = nil
            self.isAbsorbing = false
        }
        hideWorkItem = hideWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: hideWork)
    }

    private func startDragWatchdogIfNeeded() {
        guard dragWatchdogTimer == nil else { return }
        dragWatchdogTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }
            guard !self.isAbsorbing else { return }
            let isLeftMouseDown = (NSEvent.pressedMouseButtons & 1) != 0
            if !isLeftMouseDown {
                self.retract()
                return
            }
            let mouse = NSEvent.mouseLocation
            let activeBounds = self.computeCatcherFrame().insetBy(dx: -28, dy: -28)
            if !activeBounds.contains(mouse) {
                self.hoveredZone = nil
                self.retract()
            }
        }
    }

    private func cancelTimers() {
        retractWorkItem?.cancel()
        retractWorkItem = nil
        hideWorkItem?.cancel()
        hideWorkItem = nil
        dragWatchdogTimer?.invalidate()
        dragWatchdogTimer = nil
    }

    private func computeCatcherFrame() -> CGRect {
        let width = max(catcherWidth, geometry.notchRect.width + 110)
        let totalHeight = geometry.notchRect.height + catcherHeight
        let x = geometry.notchRect.midX - (width / 2)
        let y = geometry.screenFrame.maxY - totalHeight
        return CGRect(x: x, y: y, width: width, height: totalHeight)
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
        let hosting = NSHostingView(rootView: DynamicIslandDropView(controller: controller))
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

/// Sleek pitch-black Dynamic Island capsule with TWO icon-only pockets:
/// Left = Drop Shelf, Right = AirDrop.
private struct DynamicIslandDropView: View {
    @ObservedObject var controller: NotchDropCatcherController

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                DynamicIslandShape(bottomRadius: 24)
                    .fill(Color.black)
                    .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 8)
                    .overlay(
                        DynamicIslandShape(bottomRadius: 24)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.clear,
                                        Color.white.opacity(controller.hoveredZone != nil ? 0.24 : 0.12)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )

                ZStack {
                    if let icon = controller.absorbingIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .scaleEffect(controller.isAbsorbing ? 0.14 : 1.0)
                            .offset(y: controller.isAbsorbing ? -44 : 6)
                            .opacity(controller.isAbsorbing ? 0.0 : 1.0)
                    } else {
                        HStack(spacing: 10) {
                            pocketView(
                                icon: "tray.and.arrow.down.fill",
                                isActive: controller.hoveredZone == .shelf,
                                colors: [Color(red: 0.42, green: 0.84, blue: 1.0), Color(red: 0.24, green: 0.54, blue: 1.0)],
                                borderColor: Color(red: 0.35, green: 0.80, blue: 1.0)
                            )

                            pocketView(
                                icon: "airplayaudio",
                                isActive: controller.hoveredZone == .airDrop,
                                colors: [Color(red: 0.36, green: 0.90, blue: 0.72), Color(red: 0.16, green: 0.68, blue: 0.96)],
                                borderColor: Color(red: 0.30, green: 0.88, blue: 0.82)
                            )
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 4)
                        .padding(.bottom, 12)
                    }
                }
                .frame(height: 82)
            }
            .scaleEffect(
                x: controller.isExpanded ? 1.0 : 0.62,
                y: controller.isExpanded ? 1.0 : 0.26,
                anchor: .top
            )
            .opacity(controller.isExpanded ? 1.0 : 0.0)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    private func pocketView(
        icon: String,
        isActive: Bool,
        colors: [Color],
        borderColor: Color
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.white.opacity(isActive ? 0.13 : 0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(
                            isActive ? borderColor.opacity(0.90) : Color.white.opacity(0.16),
                            style: StrokeStyle(lineWidth: isActive ? 1.5 : 1.1, dash: [5, 4])
                        )
                )

            Image(systemName: icon)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(
                    LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .scaleEffect(isActive ? 1.16 : 1.0)
                .animation(.spring(response: 0.24, dampingFraction: 0.65), value: isActive)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct DynamicIslandShape: InsettableShape {
    var bottomRadius: CGFloat
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let br = min(bottomRadius, r.width / 2, r.height / 2)

        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - br))
        path.addArc(
            center: CGPoint(x: r.maxX - br, y: r.maxY - br),
            radius: br,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: r.minX + br, y: r.maxY))
        path.addArc(
            center: CGPoint(x: r.minX + br, y: r.maxY - br),
            radius: br,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}
