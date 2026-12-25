import AppKit
import Combine
import PliwNotchCore
import SwiftUI

/// Observable controller bridging `PanelStateMachine`, `NotchGeometry`, and the
/// hybrid docked / movable floating `NSPanel`.
final class NotchPanelController: NSObject, ObservableObject, NSWindowDelegate {
    static let defaultPanelSize = CGSize(width: 640, height: 420)
    static let minimumPanelSize = CGSize(width: 480, height: 320)

    @Published private(set) var stateMachine: PanelStateMachine
    @Published var geometry: NotchGeometry
    @Published var activeCorner: DropCornerPosition
    @Published var isContentVisible: Bool = false
    @Published var isShelfExpanded: Bool = true
    @Published var shelfHeight: CGFloat = 148

    let config: PliwNotchConfig
    let finderModel: FinderBrowserModel
    let photosModel: PhotosBrowserModel
    let airDropModel: AirDropModel
    let shelfModel: ShelfModel
    var onOpenSettings: (() -> Void)?
    var dropCatcherWindowsProvider: (() -> [NSWindow])?

    private var panel: FloatingNotchPanel?
    private weak var triggerWindow: NotchTriggerWindow?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var dragStartPanelOrigin: CGPoint?
    private var dragStartMouseLocation: CGPoint?
    private var hideWorkItem: DispatchWorkItem?
    private var visibilityGeneration: UInt64 = 0
    private var isAdjustingDockedFrame = false
    private var isHeaderDragging = false
    private var cancellables = Set<AnyCancellable>()

    init(
        config: PliwNotchConfig,
        geometry: NotchGeometry,
        finderModel: FinderBrowserModel,
        photosModel: PhotosBrowserModel,
        airDropModel: AirDropModel,
        shelfModel: ShelfModel
    ) {
        self.config = config
        self.geometry = geometry
        self.activeCorner = config.dropCornerPosition
        self.finderModel = finderModel
        self.photosModel = photosModel
        self.airDropModel = airDropModel
        self.shelfModel = shelfModel
        self.stateMachine = PanelStateMachine(
            autoHideOnOutsideClick: config.autoHideOnOutsideClick
        )
        super.init()

        config.$autoHideOnOutsideClick
            .sink { [weak self] value in
                self?.stateMachine.autoHideOnOutsideClick = value
            }
            .store(in: &cancellables)
    }

    deinit {
        stopEventMonitors()
    }

    func attachTriggerWindow(_ trigger: NotchTriggerWindow) {
        self.triggerWindow = trigger
    }

    func updateGeometry(_ newGeometry: NotchGeometry) {
        self.geometry = newGeometry
        if stateMachine.mode.isDocked, let panel = panel {
            let dockedFrame = newGeometry.cornerPanelFrame(size: panel.frame.size, corner: activeCorner)
            isAdjustingDockedFrame = true
            panel.setFrame(dockedFrame, display: true)
            isAdjustingDockedFrame = false
        }
    }

    func toggleFromNotchClick() {
        activeCorner = config.dropCornerPosition
        stateMachine.toggleFromNotchClick()
        syncPanelVisibility(animated: true)
    }

    func openAtCorner(_ corner: DropCornerPosition, expandShelf: Bool) {
        let wasOpen = stateMachine.mode.isOpen
        let previousCorner = activeCorner
        activeCorner = corner
        config.dropCornerPosition = corner

        if expandShelf {
            isShelfExpanded = true
            stateMachine.activeTool = .shelf
        }

        if wasOpen && stateMachine.mode.isDocked && previousCorner == corner && !expandShelf {
            stateMachine.close()
        } else {
            stateMachine.openIfClosed()
            stateMachine.snapToNotch()
        }
        syncPanelVisibility(animated: true)
    }

    func openIfClosed() {
        stateMachine.openIfClosed()
        syncPanelVisibility(animated: true)
    }

    func selectTool(_ tool: NotchToolID) {
        stateMachine.activeTool = tool
    }

    func openShelfAfterDrop() {
        stateMachine.activeTool = .shelf
        isShelfExpanded = true
        stateMachine.openIfClosed()
        syncPanelVisibility(animated: true)
    }

    func toggleShelfExpanded() {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
            isShelfExpanded.toggle()
        }
    }

    func close() {
        stateMachine.close()
        syncPanelVisibility(animated: true)
    }

    func togglePin() {
        stateMachine.isPinned.toggle()
    }

    func setDraggingFile(_ dragging: Bool) {
        stateMachine.isDraggingFile = dragging
    }

    func snapToNotch() {
        stateMachine.snapToNotch()
        guard let panel = panel else { return }
        let target = geometry.cornerPanelFrame(size: panel.frame.size, corner: activeCorner)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
        }
    }

    // MARK: - Header Drag-to-Detach & Move

    func beginHeaderDrag() {
        guard let panel = panel else { return }
        isHeaderDragging = true
        dragStartPanelOrigin = panel.frame.origin
        dragStartMouseLocation = NSEvent.mouseLocation
    }

    func updateHeaderDrag() {
        guard let panel = panel,
              let startOrigin = dragStartPanelOrigin,
              let startMouse = dragStartMouseLocation else { return }

        let currentMouse = NSEvent.mouseLocation
        let dx = currentMouse.x - startMouse.x
        let dy = currentMouse.y - startMouse.y
        let newOrigin = CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)

        let dockedOrigin = geometry.cornerPanelFrame(size: panel.frame.size, corner: activeCorner).origin
        let dist = hypot(newOrigin.x - dockedOrigin.x, newOrigin.y - dockedOrigin.y)

        stateMachine.handleHeaderDrag(currentOrigin: newOrigin, distanceFromDockedAnchor: dist)

        if stateMachine.mode.isDetached {
            panel.setFrameOrigin(newOrigin)
        }
    }

    func endHeaderDrag() {
        defer {
            isHeaderDragging = false
            dragStartPanelOrigin = nil
            dragStartMouseLocation = nil
        }
        guard let panel = panel else { return }
        let distLeft = geometry.distanceToCorner(forPanelFrame: panel.frame, corner: .bottomLeft)
        let distRight = geometry.distanceToCorner(forPanelFrame: panel.frame, corner: .bottomRight)
        let nearestCorner: DropCornerPosition = (distLeft <= distRight) ? .bottomLeft : .bottomRight
        let minDist = min(distLeft, distRight)
        if minDist <= PanelStateMachine.snapBackThreshold {
            activeCorner = nearestCorner
            config.dropCornerPosition = nearestCorner
        }
        stateMachine.finishHeaderDrag(currentOrigin: panel.frame.origin, distanceToNotch: minDist)

        if stateMachine.mode.isDocked {
            let target = geometry.cornerPanelFrame(size: panel.frame.size, corner: activeCorner)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
            }
        }
    }

    // MARK: - Panel Lifecycle & Smooth Spring Presentation

    private func ensurePanel() -> FloatingNotchPanel {
        if let existing = panel {
            return existing
        }
        let initialFrame = geometry.cornerPanelFrame(size: Self.defaultPanelSize, corner: activeCorner)
        let newPanel = FloatingNotchPanel(contentRect: initialFrame)
        newPanel.minSize = Self.minimumPanelSize
        newPanel.delegate = self

        let rootView = NotchContainerView(
            controller: self,
            config: config,
            finderModel: finderModel,
            photosModel: photosModel,
            airDropModel: airDropModel,
            shelfModel: shelfModel
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = CGRect(origin: .zero, size: initialFrame.size)
        hosting.autoresizingMask = [.width, .height]
        newPanel.contentView = hosting
        self.panel = newPanel
        return newPanel
    }

    func windowDidResize(_ notification: Notification) {
        guard !isAdjustingDockedFrame,
               !isHeaderDragging,
               stateMachine.mode.isDocked,
               let panel = panel else { return }
        let target = geometry.cornerPanelFrame(size: panel.frame.size, corner: activeCorner)
        if abs(panel.frame.origin.x - target.origin.x) > 0.5 || abs(panel.frame.origin.y - target.origin.y) > 0.5 {
            isAdjustingDockedFrame = true
            panel.setFrame(target, display: true)
            isAdjustingDockedFrame = false
        }
    }

    private func syncPanelVisibility(animated: Bool) {
        visibilityGeneration &+= 1
        let gen = visibilityGeneration
        hideWorkItem?.cancel()
        hideWorkItem = nil

        if stateMachine.mode.isOpen {
            let panel = ensurePanel()
            if stateMachine.mode.isDocked {
                let targetFrame = geometry.cornerPanelFrame(size: panel.frame.size, corner: activeCorner)
                isAdjustingDockedFrame = true
                panel.setFrame(targetFrame, display: true)
                isAdjustingDockedFrame = false
            }
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()

            finderModel.setDirectoryWatchActive(true)
            finderModel.refreshCurrent()
            shelfModel.pruneMissingFiles()
            startEventMonitors()

            if animated {
                isContentVisible = false
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.visibilityGeneration == gen, self.stateMachine.mode.isOpen else { return }
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.80, blendDuration: 0.08)) {
                        self.isContentVisible = true
                    }
                }
            } else {
                isContentVisible = true
            }
        } else {
            finderModel.setDirectoryWatchActive(false)
            stopEventMonitors()
            guard let panel = panel else { return }
            if animated {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.90)) {
                    self.isContentVisible = false
                }
                let work = DispatchWorkItem { [weak self, weak panel] in
                    guard let self = self, self.visibilityGeneration == gen, !self.stateMachine.mode.isOpen else { return }
                    panel?.orderOut(nil)
                }
                hideWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
            } else {
                isContentVisible = false
                panel.orderOut(nil)
            }
        }
    }

    private func startEventMonitors() {
        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] _ in
                guard let self = self else { return }
                if NSApp.modalWindow != nil {
                    return
                }
                let mouseLoc = NSEvent.mouseLocation
                if let panel = self.panel, panel.frame.contains(mouseLoc) {
                    return
                }
                if let trigger = self.triggerWindow, trigger.isVisible, trigger.frame.contains(mouseLoc) {
                    return
                }
                if let catchers = self.dropCatcherWindowsProvider?() {
                    for win in catchers where win.isVisible && win.frame.contains(mouseLoc) {
                        return
                    }
                }
                if self.stateMachine.handleOutsideClick() {
                    self.syncPanelVisibility(animated: true)
                }
            }
        }

        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self = self else { return event }
                if event.keyCode == 53 { // Escape
                    self.close()
                    return nil
                }

                // Do not intercept keyboard shortcuts while typing inside the search TextField
                let isEditingText = (self.panel?.firstResponder is NSTextView)
                guard !isEditingText, self.finderModel.currentLocation != .photos else {
                    return event
                }

                let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if mods == .command && event.charactersIgnoringModifiers?.lowercased() == "a" {
                    self.finderModel.selectAll()
                    return nil
                }
                if mods == .command && event.keyCode == 51 && !self.finderModel.selectedIDs.isEmpty { // Cmd + Backspace
                    self.finderModel.moveSelectedToTrash()
                    return nil
                }
                return event
            }
        }
    }

    private func stopEventMonitors() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }
}

/// Non-activating always-on-top floating NSPanel that sits cleanly below the menu bar
/// and never steals main-app focus while browsing or dragging files out.
final class FloatingNotchPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )

        self.level = .floating
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.hidesOnDeactivate = false
        self.isMovableByWindowBackground = false
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = true
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
