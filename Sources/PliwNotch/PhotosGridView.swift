import AppKit
import PliwNotchCore
import SwiftUI
import UniformTypeIdentifiers

/// Embedded Apple Photos grid inside Pliw Notch:
/// - Browse recent photos & videos from the native Photos library
/// - Drag photos/videos out directly into any open app or up into the Drop Shelf
/// - Drop images/videos from Finder, browsers, or the Drop Shelf directly into Apple Photos
struct PhotosGridView: View {
    @ObservedObject var model: PhotosBrowserModel
    @ObservedObject var config: PliwNotchConfig
    let onDragStateChanged: (Bool) -> Void

    @State private var isDropTargeted = false
    @State private var isDraggingInternalPhoto = false
    @State private var hoveredID: String?

    private let columns = [
        GridItem(.adaptive(minimum: 84, maximum: 108), spacing: 8)
    ]

    var body: some View {
        VStack(spacing: 0) {
            if !model.isAuthorized {
                permissionPrompt
            } else {
                categoryBar
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 1)

                if model.assets.isEmpty && !model.isLoading {
                    emptyState
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(model.assets) { item in
                                photoTile(item)
                            }
                        }
                        .padding(10)
                    }
                }
            }

            footerBar
        }
        .onAppear {
            model.activateAndLoad()
        }
        .onDrop(of: [.fileURL, .image, .png, .tiff], isTargeted: $isDropTargeted) { providers in
            handlePhotoImportDrop(providers: providers)
        }
        .overlay(dropOverlay)
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                categoryPill(
                    category: .all,
                    icon: "photo.on.rectangle",
                    title: L10n.t(.photosAll, lang: config.language)
                )
                categoryPill(
                    category: .favorites,
                    icon: "heart.fill",
                    title: L10n.t(.photosFavorites, lang: config.language)
                )
                categoryPill(
                    category: .screenshots,
                    icon: "camera.viewfinder",
                    title: L10n.t(.photosScreenshots, lang: config.language)
                )
                categoryPill(
                    category: .videos,
                    icon: "video.fill",
                    title: L10n.t(.photosVideos, lang: config.language)
                )
                categoryPill(
                    category: .selfies,
                    icon: "person.crop.square",
                    title: L10n.t(.photosSelfies, lang: config.language)
                )

                if !model.userAlbums.isEmpty {
                    Menu {
                        ForEach(model.userAlbums) { album in
                            Button("\(album.title) (\(album.estimatedCount))") {
                                model.selectCategory(.userAlbum(id: album.id, title: album.title))
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "rectangle.stack.fill")
                                .font(.system(size: 10, weight: .semibold))
                            Text(activeUserAlbumTitle ?? L10n.t(.photosAlbums, lang: config.language))
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            activeUserAlbumTitle != nil
                                ? Color.pink.opacity(0.38)
                                : Color.white.opacity(0.08)
                        )
                        .foregroundColor(.white.opacity(activeUserAlbumTitle != nil ? 1.0 : 0.8))
                        .clipShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
    }

    private var activeUserAlbumTitle: String? {
        if case .userAlbum(_, let title) = model.selectedCategory {
            return title
        }
        return nil
    }

    private func categoryPill(category: PhotoFilterCategory, icon: String, title: String) -> some View {
        let selected = model.selectedCategory == category
        return Button {
            model.selectCategory(category)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(selected ? .white : (category == .favorites ? .pink : .white.opacity(0.72)))
                Text(title)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .foregroundColor(selected ? .white : .white.opacity(0.8))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(selected ? Color.pink.opacity(0.38) : Color.white.opacity(0.08))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var permissionPrompt: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.pink.opacity(0.18))
                    .frame(width: 52, height: 52)
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(red: 1.0, green: 0.42, blue: 0.62), Color(red: 0.56, green: 0.44, blue: 1.0)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }

            Text(L10n.t(.photosPermissionTitle, lang: config.language))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.white)

            Text(L10n.t(.photosPermissionDesc, lang: config.language))
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.62))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            Button(L10n.t(.photosAllowAccess, lang: config.language)) {
                model.requestAuthorization()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle")
                .font(.system(size: 30, weight: .light))
                .foregroundColor(.white.opacity(0.28))
            Text(L10n.t(.photosEmpty, lang: config.language))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func photoTile(_ item: PhotoAssetItem) -> some View {
        let hovered = hoveredID == item.id
        return ZStack(alignment: .bottomTrailing) {
            Group {
                if let thumb = model.thumbnail(for: item) {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Color.white.opacity(0.08)
                        .overlay(
                            Image(systemName: "photo")
                                .font(.system(size: 18))
                                .foregroundColor(.white.opacity(0.25))
                        )
                }
            }
            .frame(minHeight: 84, maxHeight: 108)
            .aspectRatio(1, contentMode: .fill)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(hovered ? 0.45 : 0.10), lineWidth: hovered ? 1.5 : 0.8)
            )

            if let duration = item.durationText {
                HStack(spacing: 3) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 7.5))
                    Text(duration)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.65))
                .clipShape(Capsule())
                .padding(5)
            } else if item.isLivePhoto {
                Image(systemName: "livephoto")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))
                    .padding(4)
                    .background(Color.black.opacity(0.55))
                    .clipShape(Circle())
                    .padding(5)
            }
        }
        .onHover { isOver in
            hoveredID = isOver ? item.id : (hoveredID == item.id ? nil : hoveredID)
        }
        .overlay(
            DraggablePhotoOverlay(
                item: item,
                onMouseDownPrepare: { model.prepareExport(for: item) },
                dragWriterProvider: {
                    if let url = model.fastDragURLOrNil(for: item) {
                        return url as NSURL
                    }
                    return model.makeFilePromiseProvider(for: item)
                },
                dragIconProvider: { model.thumbnail(for: item) ?? NSImage() },
                onDoubleClick: { model.openItem(item) },
                onDragStateChanged: { dragging in
                    isDraggingInternalPhoto = dragging
                    onDragStateChanged(dragging)
                },
                contextMenuBuilder: { buildContextMenu(for: item) }
            )
        )
    }

    private var footerBar: some View {
        HStack {
            Text("\(model.assets.count) \(L10n.t(.itemsCount, lang: config.language))")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(.white.opacity(0.45))

            Spacer()

            Button {
                model.openPhotosApp()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 10))
                    Text(L10n.t(.openInPhotos, lang: config.language))
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundColor(.white.opacity(0.62))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Color.white.opacity(0.06))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.02))
    }

    @ViewBuilder
    private var dropOverlay: some View {
        if isDropTargeted && model.isAuthorized && !isDraggingInternalPhoto {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.pink, style: StrokeStyle(lineWidth: 2, dash: [6]))
                .background(Color.pink.opacity(0.14))
                .overlay(
                    Text(L10n.t(.photosDropHint, lang: config.language))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.78))
                        .clipShape(Capsule())
                )
                .padding(8)
        }
    }

    private func handlePhotoImportDrop(providers: [NSItemProvider]) -> Bool {
        // Never re-import a photo that was dragged from inside PhotosGridView itself
        guard model.isAuthorized, !isDraggingInternalPhoto else { return false }
        var fileURLs: [URL] = []
        var imageDatas: [Data] = []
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
            }
        }

        group.notify(queue: .main) {
            if !fileURLs.isEmpty {
                model.importFileURLs(fileURLs)
            }
            for data in imageDatas {
                model.importImageData(data)
            }
        }
        return handled
    }

    private func buildContextMenu(for item: PhotoAssetItem) -> NSMenu {
        let menu = NSMenu()
        let lang = config.language
        let actions: [(String, () -> Void)] = [
            (L10n.t(.openItem, lang: lang), { model.openItem(item) }),
            (L10n.t(.airDropContextAction, lang: lang), {
                DispatchQueue.global(qos: .userInitiated).async {
                    let urls = model.fileURLsForAirDrop(item: item)
                    AirDropModel.sendNow(urls: urls)
                }
            }),
            (L10n.t(.copyFile, lang: lang), { model.copyItem(item) }),
            (L10n.t(.openInPhotos, lang: lang), { model.openPhotosApp() })
        ]
        for (title, closure) in actions {
            let menuItem = NSMenuItem(
                title: title,
                action: #selector(PhotoMenuProxy.invoke(_:)),
                keyEquivalent: ""
            )
            let proxy = PhotoMenuProxy(action: closure)
            menuItem.target = proxy
            menuItem.representedObject = proxy
            menu.addItem(menuItem)
        }
        return menu
    }
}

/// Native AppKit `NSDraggingSource` bridge for dragging Apple Photos assets directly
/// out of Pliw Notch into any macOS app or into the Drop Shelf.
private struct DraggablePhotoOverlay: NSViewRepresentable {
    let item: PhotoAssetItem
    let onMouseDownPrepare: () -> Void
    let dragWriterProvider: () -> NSPasteboardWriting?
    let dragIconProvider: () -> NSImage
    let onDoubleClick: () -> Void
    let onDragStateChanged: (Bool) -> Void
    let contextMenuBuilder: () -> NSMenu

    func makeNSView(context: Context) -> DraggablePhotoNSView {
        let view = DraggablePhotoNSView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: DraggablePhotoNSView, context: Context) {
        nsView.onMouseDownPrepare = onMouseDownPrepare
        nsView.dragWriterProvider = dragWriterProvider
        nsView.dragIconProvider = dragIconProvider
        nsView.onDoubleClick = onDoubleClick
        nsView.onDragStateChanged = onDragStateChanged
        nsView.contextMenuBuilder = contextMenuBuilder
    }
}

private final class DraggablePhotoNSView: NSView, NSDraggingSource {
    var onMouseDownPrepare: (() -> Void)?
    var dragWriterProvider: (() -> NSPasteboardWriting?)?
    var dragIconProvider: (() -> NSImage)?
    var onDoubleClick: (() -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?
    var contextMenuBuilder: (() -> NSMenu)?

    private var mouseDownPoint: CGPoint?
    private var didStartDrag = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
        onMouseDownPrepare?()
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 4 else { return }
        guard let writer = dragWriterProvider?() else { return }

        didStartDrag = true
        onDragStateChanged?(true)

        let rawIcon = dragIconProvider?() ?? NSImage(systemSymbolName: "photo", accessibilityDescription: nil) ?? NSImage()
        let icon = (rawIcon.copy() as? NSImage) ?? rawIcon
        let size = CGSize(width: 56, height: 56)
        icon.size = size

        let dragItem = NSDraggingItem(pasteboardWriter: writer)
        let frame = NSRect(x: current.x - size.width / 2, y: current.y - size.height / 2, width: size.width, height: size.height)
        dragItem.setDraggingFrame(frame, contents: icon)

        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        didStartDrag = false
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = contextMenuBuilder?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        [.copy, .move, .link, .generic]
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        mouseDownPoint = nil
        didStartDrag = false
        onDragStateChanged?(false)
    }
}

private final class PhotoMenuProxy: NSObject {
    let action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }
    @objc func invoke(_ sender: Any?) { action() }
}
