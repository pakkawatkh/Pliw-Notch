import AppKit
import Combine
import PliwNotchCore

/// Menu bar status item for quick access to Pliw Notch controls and settings.
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let config: PliwNotchConfig
    private let onTogglePanel: () -> Void
    private let onSnapToNotch: () -> Void
    private let onOpenSettings: () -> Void
    private let onCheckUpdates: () -> Void
    private var cancellables = Set<AnyCancellable>()

    init(
        config: PliwNotchConfig,
        onTogglePanel: @escaping () -> Void,
        onSnapToNotch: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onCheckUpdates: @escaping () -> Void
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.config = config
        self.onTogglePanel = onTogglePanel
        self.onSnapToNotch = onSnapToNotch
        self.onOpenSettings = onOpenSettings
        self.onCheckUpdates = onCheckUpdates
        super.init()

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "macbook", accessibilityDescription: "Pliw Notch")
            image?.isTemplate = true
            button.image = image
            button.toolTip = nil
        }

        rebuildMenu()

        config.$language
            .sink { [weak self] _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)
    }

    private func rebuildMenu() {
        let lang = config.language
        let menu = NSMenu()

        let toggleItem = NSMenuItem(
            title: L10n.t(.toggleNotchPanel, lang: lang),
            action: #selector(handleToggle),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let snapItem = NSMenuItem(
            title: L10n.t(.snapToNotch, lang: lang),
            action: #selector(handleSnap),
            keyEquivalent: ""
        )
        snapItem.target = self
        menu.addItem(snapItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: L10n.t(.settings, lang: lang),
            action: #selector(handleSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateItem = NSMenuItem(
            title: L10n.t(.checkForUpdates, lang: lang),
            action: #selector(handleCheckUpdates),
            keyEquivalent: ""
        )
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.t(.quit, lang: lang),
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func handleToggle() { onTogglePanel() }
    @objc private func handleSnap() { onSnapToNotch() }
    @objc private func handleSettings() { onOpenSettings() }
    @objc private func handleCheckUpdates() { onCheckUpdates() }
    @objc private func handleQuit() { NSApp.terminate(nil) }
}
