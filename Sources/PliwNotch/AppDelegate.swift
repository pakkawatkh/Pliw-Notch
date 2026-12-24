import AppKit
import Combine
import PliwNotchCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var config: PliwNotchConfig!
    private var finderModel: FinderBrowserModel!
    private var photosModel: PhotosBrowserModel!
    private var airDropModel: AirDropModel!
    private var shelfModel: ShelfModel!
    private var panelController: NotchPanelController!
    private var dropCatcherController: NotchDropCatcherController!
    private var triggerWindow: NotchTriggerWindow!
    private var statusBarController: StatusBarController!
    private var updateChecker: UpdateChecker!
    private var settingsWindow: NSWindow?
    private var activeDisplayID: CGDirectDisplayID?
    private var multiDisplayMouseMonitor: Any?
    private var screenSyncWorkItem: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        config = PliwNotchConfig()
        finderModel = FinderBrowserModel(config: config)
        photosModel = PhotosBrowserModel(config: config)
        airDropModel = AirDropModel()
        shelfModel = ShelfModel()
        updateChecker = UpdateChecker(config: config)

        let geometry = computeActiveNotchGeometry()
        panelController = NotchPanelController(
            config: config,
            geometry: geometry,
            finderModel: finderModel,
            photosModel: photosModel,
            airDropModel: airDropModel,
            shelfModel: shelfModel
        )
        panelController.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }

        dropCatcherController = NotchDropCatcherController(
            config: config,
            geometry: geometry
        )
        panelController.dropCatcherWindowProvider = { [weak self] in
            self?.dropCatcherController.panelWindow
        }
        dropCatcherController.onDropToShelf = { [weak self] pasteboard in
            guard let self = self else { return nil }
            let accepted = self.shelfModel.ingest(pasteboard: pasteboard)
            guard accepted else { return nil }
            if let topItem = self.shelfModel.items.first {
                return self.shelfModel.icon(for: topItem)
            }
            return NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        }
        dropCatcherController.onDropToAirDrop = { [weak self] pasteboard in
            self?.airDropModel.sendFromPasteboard(pasteboard)
        }

        triggerWindow = NotchTriggerWindow(frame: geometry.triggerWindowFrame)
        triggerWindow.showHoverGlow = config.showHoverGlow
        triggerWindow.isPanelOpenProvider = { [weak self] in
            self?.panelController.stateMachine.mode.isOpen ?? false
        }
        triggerWindow.onNotchClicked = { [weak self] in
            self?.dropCatcherController.retract()
            self?.panelController.toggleFromNotchClick()
        }
        panelController.$stateMachine
            .map { $0.mode.isDocked }
            .removeDuplicates()
            .sink { [weak self] docked in
                self?.triggerWindow.isPanelDocked = docked
            }
            .store(in: &cancellables)
        triggerWindow.onDragEnteredNotch = { [weak self] in
            guard let self = self else { return }
            // Only morph out the compact Dynamic Island Drop Catcher if the main panel is closed.
            if !self.panelController.stateMachine.mode.isOpen {
                self.dropCatcherController.showForDrag()
            }
        }
        triggerWindow.onDragExitedNotch = { [weak self] in
            self?.dropCatcherController.scheduleRetractIfNotHovering(delay: 0.25)
        }
        triggerWindow.onPasteboardDropped = { [weak self] pasteboard in
            guard let self = self else { return false }
            if self.panelController.stateMachine.mode.isOpen {
                return self.shelfModel.ingest(pasteboard: pasteboard)
            }
            return self.dropCatcherController.handleDrop(pasteboard: pasteboard, zone: .shelf)
        }
        panelController.attachTriggerWindow(triggerWindow)
        syncTriggerVisibility(geometry: geometry)

        statusBarController = StatusBarController(
            config: config,
            onTogglePanel: { [weak self] in self?.panelController.toggleFromNotchClick() },
            onSnapToNotch: { [weak self] in
                self?.panelController.openIfClosed()
                self?.panelController.snapToNotch()
            },
            onOpenSettings: { [weak self] in self?.openSettingsWindow() },
            onCheckUpdates: { [weak self] in self?.updateChecker.checkForUpdates(silent: false) }
        )

        config.$showHoverGlow
            .sink { [weak self] show in
                self?.triggerWindow.showHoverGlow = show
            }
            .store(in: &cancellables)

        config.$enableOnExternalDisplays
            .sink { [weak self] _ in
                self?.updateMultiDisplayMouseMonitor()
                self?.scheduleScreenRecalculation()
            }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleActiveSpaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        updateMultiDisplayMouseMonitor()

        // Silent background update check shortly after launch
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.updateChecker.checkForUpdates(silent: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        screenSyncWorkItem?.cancel()
        if let monitor = multiDisplayMouseMonitor {
            NSEvent.removeMonitor(monitor)
            multiDisplayMouseMonitor = nil
        }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func handleScreenParametersChanged() {
        updateMultiDisplayMouseMonitor()
        scheduleScreenRecalculation()
    }

    @objc private func handleActiveSpaceChanged() {
        scheduleScreenRecalculation()
    }

    private func scheduleScreenRecalculation(delay: TimeInterval = 0.08) {
        screenSyncWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.recalculateScreens()
        }
        screenSyncWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func updateMultiDisplayMouseMonitor() {
        let shouldMonitor = config.enableOnExternalDisplays && NSScreen.screens.count > 1
        if shouldMonitor && multiDisplayMouseMonitor == nil {
            multiDisplayMouseMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDragged]
            ) { [weak self] _ in
                guard let self = self,
                      self.config.enableOnExternalDisplays,
                      !self.panelController.stateMachine.mode.isOpen else { return }
                let mouseLoc = NSEvent.mouseLocation
                guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }),
                      let id = Self.displayID(for: screen),
                      id != self.activeDisplayID else { return }
                self.recalculateScreens()
            }
        } else if !shouldMonitor, let monitor = multiDisplayMouseMonitor {
            NSEvent.removeMonitor(monitor)
            multiDisplayMouseMonitor = nil
        }
    }

    private func recalculateScreens() {
        let geometry = computeActiveNotchGeometry()
        triggerWindow.updateGeometry(geometry)
        panelController.updateGeometry(geometry)
        dropCatcherController.updateGeometry(geometry)
        syncTriggerVisibility(geometry: geometry)
    }

    private func syncTriggerVisibility(geometry: NotchGeometry) {
        if geometry.hasHardwareNotch || config.enableOnExternalDisplays {
            triggerWindow.orderFrontRegardless()
        } else {
            triggerWindow.orderOut(nil)
        }
    }

    private static func screenHasHardwareNotch(_ screen: NSScreen) -> Bool {
        if let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            return left.width > 0 && right.width > 0 && right.minX > left.maxX
        }
        return false
    }

    private static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    private func computeActiveNotchGeometry() -> NotchGeometry {
        let notchedScreen = NSScreen.screens.first(where: Self.screenHasHardwareNotch)
        let mouseLoc = NSEvent.mouseLocation
        let mouseScreen = NSScreen.screens.first { NSMouseInRect(mouseLoc, $0.frame, false) }

        let targetScreen: NSScreen?
        if config.enableOnExternalDisplays {
            targetScreen = mouseScreen ?? NSScreen.main ?? notchedScreen ?? NSScreen.screens.first
        } else {
            targetScreen = notchedScreen ?? NSScreen.main ?? NSScreen.screens.first
        }

        guard let screen = targetScreen else {
            activeDisplayID = nil
            return NotchGeometry(
                screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                auxiliaryTopLeftArea: nil,
                auxiliaryTopRightArea: nil
            )
        }

        activeDisplayID = Self.displayID(for: screen)
        let menuBarHeight = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        return NotchGeometry(
            screenFrame: screen.frame,
            auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea,
            auxiliaryTopRightArea: screen.auxiliaryTopRightArea,
            menuBarHeight: menuBarHeight
        )
    }

    private func openSettingsWindow() {
        panelController.close()
        dropCatcherController.retract()

        if let existing = settingsWindow {
            existing.title = L10n.t(.settingsTitle, lang: config.language)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = SettingsView(config: config) { [weak self] in
            self?.updateChecker.checkForUpdates(silent: false)
        }
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        window.title = L10n.t(.settingsTitle, lang: config.language)
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = window
    }
}
