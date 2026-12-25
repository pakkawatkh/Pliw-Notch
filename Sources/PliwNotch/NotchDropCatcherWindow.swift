import AppKit
import Combine
import PliwNotchCore
import SwiftUI

enum DropCatcherZone: Equatable {
    case shelf
    case airDrop
}

/// Compact icon-only Bottom-Corner Drop Capsule that slides smoothly up from the bottom edge
/// (beside the macOS Dock — zero Mission Control, zero Hot Corner, zero Dock collision)
/// whenever a file/content drag begins anywhere on screen:
/// - Left Icon: Drop Shelf
/// - Right Icon: AirDrop
/// The invisible drop hit-box extends flush down to `y = screenFrame.minY` (`0pt` bottom edge)
/// so the user can effortlessly slam the cursor straight against the bottom bezel to drop.
final class NotchDropCatcherController: ObservableObject {
    @Published var isExpanded: Bool = false
    @Published var hoveredZone: DropCatcherZone? = nil
    @Published var absorbingIcon: NSImage? = nil
    @Published var isAbsorbing: Bool = false

    static let capsuleWidth: CGFloat = 140
    static let capsuleHeight: CGFloat = 48
    static let horizontalPad: CGFloat = 12
    static let topPad: CGFloat = 10
    static let bottomVisualLift: CGFloat = 8
    /// Inset from the extreme left/right corner so macOS Hot Corners (Quick Note) and
    /// horizontal Space-switch edges are never triggered while sitting cleanly beside the Dock.
    static let cornerSideInset: CGFloat = 40

    let config: PliwNotchConfig
    var onDropToShelf: ((NSPasteboard) -> NSImage?)?
    var onDropToAirDrop: ((NSPasteboard) -> NSImage?)?

    private var window: NotchDropCatcherPanel?
    private var geometry: NotchGeometry
    private var retractWorkItem: DispatchWorkItem?
    private var hideWorkItem: DispatchWorkItem?
    private var dragWatchdogTimer: Timer?
    private var lifecycleGeneration: UInt64 = 0
    private var cancellables = Set<AnyCancellable>()

    var panelWindow: NSWindow? { window }

    init(config: PliwNotchConfig, geometry: NotchGeometry) {
        self.config = config
        self.geometry = geometry

        config.$dropCornerPosition
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self, let window = self.window else { return }
                    window.setFrame(self.computeCatcherFrame(), display: true)
                }
            }
            .store(in: &cancellables)
    }

    deinit {
        cancelTimers()
    }

    func updateGeometry(_ newGeometry: NotchGeometry) {
        self.geometry = newGeometry
        if let window = window {
            window.setFrame(computeCatcherFrame(), display: true)
        }
    }

    /// Slides the icon-only Drop Capsule smoothly up from the bottom corner
    /// and keeps it ready for the duration of the active drag session.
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
                withAnimation(.spring(response: 0.32, dampingFraction: 0.78, blendDuration: 0.08)) {
                    self.isExpanded = true
                }
            }
        }
    }

    /// Clears hover highlight when cursor leaves the capsule while dragging,
    /// or retracts once the mouse button is released.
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

    /// Handles a drop into either the Left (Shelf) or Right (AirDrop) icon pocket.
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
            panel.setFrame(computeCatcherFrame(), display: true)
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

        let retractWork = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen else { return }
            self.retract()
        }
        retractWorkItem = retractWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: retractWork)
        return true
    }

    func retract() {
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        cancelTimers()
        hoveredZone = nil
        window?.ignoresMouseEvents = true

        withAnimation(.spring(response: 0.26, dampingFraction: 0.88, blendDuration: 0.06)) {
            self.isExpanded = false
        }
        let hideWork = DispatchWorkItem { [weak self] in
            guard let self = self, self.lifecycleGeneration == gen, !self.isExpanded else { return }
            self.window?.orderOut(nil)
            self.absorbingIcon = nil
            self.isAbsorbing = false
        }
        hideWorkItem = hideWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: hideWork)
    }

    private func updateHoveredZoneFromScreenCursor() {
        let mouse = NSEvent.mouseLocation
        let hitRect = computeCatcherFrame()
        if hitRect.contains(mouse) {
            let inferred: DropCatcherZone = mouse.x < hitRect.midX ? .shelf : .airDrop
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
        let totalWidth = Self.capsuleWidth + (Self.horizontalPad * 2)
        let totalHeight = Self.capsuleHeight + Self.topPad + Self.bottomVisualLift
        let x: CGFloat
        switch config.dropCornerPosition {
        case .bottomRight:
            x = geometry.screenFrame.maxX - totalWidth - Self.cornerSideInset
        case .bottomLeft:
            x = geometry.screenFrame.minX + Self.cornerSideInset
        }
        // Flush with the very bottom pixel of the screen so slamming the mouse down always hits!
        let y = geometry.screenFrame.minY
        return CGRect(x: x, y: y, width: totalWidth, height: totalHeight)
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
        let hosting = NSHostingView(rootView: BottomCornerDropCapsuleView(controller: controller))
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
        // Near-invisible alpha ensures the entire bottom-edge hit box (down to y = 0)
        // reliably catches dropped items even in the 8pt visual breathing space below the pill.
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

/// Sleek icon-only frosted dark capsule floating near the bottom corner of the screen:
/// Left Icon = Drop Shelf, Right Icon = AirDrop.
private struct BottomCornerDropCapsuleView: View {
    @ObservedObject var controller: NotchDropCatcherController

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            ZStack {
                ZStack {
                    VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                    Color.black.opacity(0.62)
                }
                .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                .shadow(
                    color: Color.black.opacity(controller.isExpanded ? 0.36 : 0.0),
                    radius: 10,
                    x: 0,
                    y: 4
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(controller.hoveredZone != nil ? 0.30 : 0.18),
                                    Color.white.opacity(0.09)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                )

                HStack(spacing: 6) {
                    // LEFT ICON: Drop Shelf
                    ZStack {
                        if let icon = controller.absorbingIcon {
                            Image(nsImage: icon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 26, height: 26)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .scaleEffect(controller.isAbsorbing ? 0.22 : 1.0)
                                .offset(y: controller.isAbsorbing ? 14 : 0)
                                .opacity(controller.isAbsorbing ? 0.0 : 1.0)
                        } else {
                            capsuleIconPocket(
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

                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 1, height: 20)

                    // RIGHT ICON: AirDrop
                    capsuleIconPocket(
                        icon: "airplayaudio",
                        isActive: controller.hoveredZone == .airDrop,
                        accentColors: [
                            Color(red: 0.34, green: 0.92, blue: 0.74),
                            Color(red: 0.18, green: 0.70, blue: 0.98)
                        ],
                        glowColor: Color(red: 0.30, green: 0.88, blue: 0.82)
                    )
                }
                .padding(5)
            }
            .frame(
                width: NotchDropCatcherController.capsuleWidth,
                height: NotchDropCatcherController.capsuleHeight
            )
            .scaleEffect(controller.isExpanded ? 1.0 : 0.86, anchor: .bottom)
            .offset(y: controller.isExpanded ? 0 : 34)
            .opacity(controller.isExpanded ? 1.0 : 0.0)
        }
        .padding(.horizontal, NotchDropCatcherController.horizontalPad)
        .padding(.top, NotchDropCatcherController.topPad)
        .padding(.bottom, NotchDropCatcherController.bottomVisualLift)
        .preferredColorScheme(.dark)
    }

    private func capsuleIconPocket(
        icon: String,
        isActive: Bool,
        accentColors: [Color],
        glowColor: Color
    ) -> some View {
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
                .scaleEffect(isActive ? 1.18 : 1.0)
                .shadow(color: isActive ? glowColor.opacity(0.55) : .clear, radius: 6, x: 0, y: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isActive)
    }
}
