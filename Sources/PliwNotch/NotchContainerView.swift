import AppKit
import PliwNotchCore
import SwiftUI
import UniformTypeIdentifiers

/// Root SwiftUI shell inside `FloatingNotchPanel`:
/// - Appears cleanly below the MacBook notch & Menu Bar with a smooth spring pop-down animation
/// - Layered frosted dark glass card with specular top-edge sheen and crisp luminous border
/// - Drag handle on the header bar to detach & float freely anywhere on screen
/// - Pin, Snap-to-Notch, Settings, and Close controls
struct NotchContainerView: View {
    @ObservedObject var controller: NotchPanelController
    @ObservedObject var config: PliwNotchConfig
    @ObservedObject var finderModel: FinderBrowserModel
    @ObservedObject var photosModel: PhotosBrowserModel
    @ObservedObject var airDropModel: AirDropModel
    @ObservedObject var shelfModel: ShelfModel

    @State private var isHeaderAirDropTargeted = false

    private var isDocked: Bool { controller.stateMachine.mode.isDocked }
    private var isDetached: Bool { controller.stateMachine.mode.isDetached }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .background(HeaderDragCaptureView(controller: controller))

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)

            // Collapsible & Vertically Resizable Drop Shelf right above Express Finder
            if controller.isShelfExpanded {
                ShelfStripView(
                    model: shelfModel,
                    config: config,
                    shelfHeight: $controller.shelfHeight,
                    currentFolderURL: finderModel.currentDirectoryURL,
                    onSaveToCurrentFolder: { url in
                        finderModel.handleDroppedFiles([url])
                    },
                    onCollapse: {
                        controller.toggleShelfExpanded()
                    },
                    onDragStateChanged: { dragging in
                        controller.setDraggingFile(dragging)
                    }
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            ExpressFinderView(
                model: finderModel,
                photosModel: photosModel,
                config: config,
                onDragStateChanged: { dragging in
                    controller.setDraggingFile(dragging)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDetached ? 0.28 : 0.18),
                            Color.white.opacity(0.12)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.0
                )
        )
        .scaleEffect(
            x: controller.isContentVisible ? 1.0 : 0.94,
            y: controller.isContentVisible ? 1.0 : 0.92,
            anchor: controller.activeCorner == .bottomLeft ? .bottomLeading : .bottomTrailing
        )
        .offset(y: controller.isContentVisible ? 0 : 12)
        .opacity(controller.isContentVisible ? 1.0 : 0.0)
        .preferredColorScheme(.dark)
    }

    private var panelBackground: some View {
        ZStack {
            VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
            LinearGradient(
                colors: [
                    Color.black.opacity(0.28),
                    Color.black.opacity(0.16)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            // Minimal Drop Shelf toggle pill only (drag anywhere on empty header space to move window)
            Button {
                    controller.toggleShelfExpanded()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(
                                controller.isShelfExpanded
                                    ? Color(red: 0.42, green: 0.84, blue: 1.0)
                                    : .white.opacity(0.68)
                            )
                        if !shelfModel.items.isEmpty {
                            Text("\(shelfModel.items.count)")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.85))
                                .clipShape(Capsule())
                        }
                        Image(systemName: controller.isShelfExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(.white.opacity(0.65))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(controller.isShelfExpanded ? 0.16 : 0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(L10n.t(.toolShelf, lang: config.language))

                // Top Header AirDrop Drop Box / Shortcut Pill
                Button {
                    let shareItems: [Any] = shelfModel.items.compactMap { item in
                        if let fileURL = item.fileURL { return fileURL }
                        if let webURL = item.webURL { return webURL }
                        if let text = item.payload { return text }
                        return nil
                    }
                    AirDropModel.sendItems(shareItems)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "airplayaudio")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(
                                isHeaderAirDropTargeted
                                    ? .white
                                    : Color(red: 0.34, green: 0.88, blue: 0.82)
                            )
                        Text(L10n.t(.airDrop, lang: config.language))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(isHeaderAirDropTargeted ? 1.0 : 0.86))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        isHeaderAirDropTargeted
                            ? Color(red: 0.22, green: 0.72, blue: 0.96).opacity(0.65)
                            : Color.white.opacity(0.10)
                    )
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                isHeaderAirDropTargeted
                                    ? Color(red: 0.40, green: 0.92, blue: 0.88)
                                    : Color.white.opacity(0.14),
                                lineWidth: isHeaderAirDropTargeted ? 1.4 : 0.8
                            )
                    )
                }
                .buttonStyle(.plain)
                .onDrop(of: [.fileURL, .url, .image, .png, .tiff, .plainText], isTargeted: $isHeaderAirDropTargeted) { providers in
                    handleHeaderAirDrop(providers: providers)
                }
                .help(L10n.t(.airDropDropHint, lang: config.language))

                Spacer()

                // Snap back to Notch pill (shown when detached)
                if isDetached {
                    Button {
                        controller.snapToNotch()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.to.line.compact")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(L10n.t(.snapToNotch, lang: config.language))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(Color.accentColor.opacity(0.32))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t(.snapToNotch, lang: config.language))
                }

                // Pin toggle (docked mode)
                if isDocked {
                    HeaderIconButton(
                        systemName: controller.stateMachine.isPinned ? "pin.fill" : "pin",
                        activeColor: controller.stateMachine.isPinned ? .yellow : nil,
                        helpText: L10n.t(
                            controller.stateMachine.isPinned ? .unpinPanel : .pinPanel,
                            lang: config.language
                        )
                    ) {
                        controller.togglePin()
                    }
                }

                HeaderIconButton(
                    systemName: "gearshape",
                    activeColor: nil,
                    helpText: L10n.t(.settings, lang: config.language)
                ) {
                    controller.onOpenSettings?()
                }

            HeaderIconButton(
                systemName: "xmark",
                activeColor: nil,
                helpText: L10n.t(.closePanel, lang: config.language)
            ) {
                controller.close()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func handleHeaderAirDrop(providers: [NSItemProvider]) -> Bool {
        var fileURLs: [URL] = []
        var webURLs: [URL] = []
        var imageDatas: [Data] = []
        var texts: [String] = []
        let group = DispatchGroup()
        var handled = false

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                    var resolved: URL?
                    if let raw = data as? Data, let rawURL = URL(dataRepresentation: raw, relativeTo: nil) {
                        resolved = ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
                    } else if let rawURL = data as? URL {
                        resolved = ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
                    }
                    DispatchQueue.main.async {
                        if let resolved { fileURLs.append(resolved) }
                        group.leave()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
                handled = true
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, _ in
                    DispatchQueue.main.async {
                        if let data { imageDatas.append(data) }
                        group.leave()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                handled = true
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    DispatchQueue.main.async {
                        if let data { imageDatas.append(data) }
                        group.leave()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                handled = true
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { data, _ in
                    var webURL: URL?
                    if let raw = data as? Data, let url = URL(dataRepresentation: raw, relativeTo: nil), !url.isFileURL {
                        webURL = url
                    } else if let url = data as? URL, !url.isFileURL {
                        webURL = url
                    }
                    DispatchQueue.main.async {
                        if let webURL { webURLs.append(webURL) }
                        group.leave()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                handled = true
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { data, _ in
                    var text: String?
                    if let str = data as? String {
                        text = str
                    } else if let raw = data as? Data, let str = String(data: raw, encoding: .utf8) {
                        text = str
                    }
                    DispatchQueue.main.async {
                        if let text { texts.append(text) }
                        group.leave()
                    }
                }
            }
        }

        group.notify(queue: .main) {
            if !fileURLs.isEmpty {
                AirDropModel.sendNow(urls: fileURLs)
            } else if let firstImage = imageDatas.first {
                airDropModel.addImageData(firstImage)
                if let last = airDropModel.queuedItems.last {
                    AirDropModel.sendNow(urls: [last.url])
                }
            } else if !webURLs.isEmpty {
                AirDropModel.sendItems(webURLs)
            } else if let firstText = texts.first?.trimmingCharacters(in: .whitespacesAndNewlines), !firstText.isEmpty {
                if let url = URL(string: firstText), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    AirDropModel.sendItems([url])
                } else {
                    AirDropModel.sendItems([firstText])
                }
            }
        }
        return handled
    }
}

private struct HeaderIconButton: View {
    let systemName: String
    let activeColor: Color?
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(activeColor ?? (isHovered ? .white : .white.opacity(0.68)))
                .frame(width: 26, height: 26)
                .background(
                    Circle()
                        .fill(
                            activeColor != nil
                                ? Color.white.opacity(0.16)
                                : (isHovered ? Color.white.opacity(0.14) : Color.white.opacity(0.06))
                        )
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

/// AppKit mouse-drag bridge so dragging the header smoothly moves the NSPanel
/// without interfering with SwiftUI buttons or file drag-and-drop inside the body.
private struct HeaderDragCaptureView: NSViewRepresentable {
    let controller: NotchPanelController

    func makeNSView(context: Context) -> HeaderDragNSView {
        let view = HeaderDragNSView()
        view.controller = controller
        return view
    }

    func updateNSView(_ nsView: HeaderDragNSView, context: Context) {
        nsView.controller = controller
    }
}

private final class HeaderDragNSView: NSView {
    weak var controller: NotchPanelController?

    override func mouseDown(with event: NSEvent) {
        controller?.beginHeaderDrag()
    }

    override func mouseDragged(with event: NSEvent) {
        controller?.updateHeaderDrag()
    }

    override func mouseUp(with event: NSEvent) {
        controller?.endHeaderDrag()
    }
}

/// Reusable frosted-glass NSVisualEffectView wrapper.
struct VisualEffectBlur: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}
