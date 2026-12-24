import AppKit
import PliwNotchCore
import SwiftUI
import UniformTypeIdentifiers

/// Vertically resizable Drop Shelf positioned directly above Express Finder.
/// - Drag the bottom resize bar up/down to expand or shrink the shelf area (76pt – 300pt)
/// - Automatically switches between spacious large-thumbnail grid cards and compact row cards
/// - Supports drag-and-drop between the Shelf, Express Finder folders, and external apps
struct ShelfStripView: View {
    static let minHeight: CGFloat = 76
    static let maxHeight: CGFloat = 300

    @ObservedObject var model: ShelfModel
    @ObservedObject var config: PliwNotchConfig
    @Binding var shelfHeight: CGFloat
    let currentFolderURL: URL?
    let onSaveToCurrentFolder: (URL) -> Void
    let onCollapse: () -> Void
    let onDragStateChanged: (Bool) -> Void

    @State private var isDropTargeted = false
    @State private var hoveredID: UUID?
    @State private var isResizing = false
    @State private var isHoveringResizeBar = false
    @State private var dragStartHeight: CGFloat?

    private var isSpaciousMode: Bool { shelfHeight >= 122 }

    private var gridColumns: [GridItem] {
        if isSpaciousMode {
            return [GridItem(.adaptive(minimum: 108, maximum: 136), spacing: 10)]
        } else {
            return [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 8)]
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.items.isEmpty {
                emptyCompactBar
            } else {
                populatedArea
            }

            resizeDividerBar
        }
        .background(
            isDropTargeted
                ? Color(red: 0.25, green: 0.74, blue: 1.0).opacity(0.20)
                : Color.white.opacity(0.04)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 0)
                .strokeBorder(
                    isDropTargeted ? Color(red: 0.30, green: 0.78, blue: 1.0) : Color.clear,
                    style: StrokeStyle(lineWidth: 1.5, dash: [5])
                )
        )
        .onDrop(of: [.fileURL, .image, .png, .tiff, .url, .plainText], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    private var emptyCompactBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isDropTargeted ? Color(red: 0.35, green: 0.82, blue: 1.0) : .white.opacity(0.5))
            Text(
                isDropTargeted
                    ? L10n.t(.shelfDropHere, lang: config.language)
                    : L10n.t(.shelfEmptyTitle, lang: config.language)
            )
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(isDropTargeted ? .white : .white.opacity(0.5))
            .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var populatedArea: some View {
        VStack(spacing: 0) {
            // Top bar: title + count + clear all + collapse
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(red: 0.38, green: 0.80, blue: 1.0))
                    Text(L10n.t(.toolShelf, lang: config.language))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.82))
                    Text("\(model.items.count)")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.85))
                        .clipShape(Capsule())
                }

                Spacer()

                let shareItems: [Any] = model.items.compactMap { item in
                    if let fileURL = item.fileURL { return fileURL }
                    if let webURL = item.webURL { return webURL }
                    if let text = item.payload { return text }
                    return nil
                }
                if !shareItems.isEmpty {
                    Button {
                        AirDropModel.sendItems(shareItems)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "airplayaudio")
                                .font(.system(size: 10, weight: .semibold))
                            Text(L10n.t(.airDrop, lang: config.language))
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Color(red: 0.22, green: 0.68, blue: 1.0).opacity(0.42))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        model.clearAll()
                    }
                } label: {
                    Text(L10n.t(.shelfClearAll, lang: config.language))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.red.opacity(0.88))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Color.red.opacity(0.13))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button(action: onCollapse) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white.opacity(0.65))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.top, 7)
            .padding(.bottom, 5)

            // Vertically scrollable multi-row grid of clear item cards
            ScrollView(.vertical, showsIndicators: true) {
                LazyVGrid(columns: gridColumns, spacing: 10) {
                    ForEach(model.items) { item in
                        if isSpaciousMode {
                            spaciousShelfCard(item)
                        } else {
                            compactShelfCard(item)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
            .frame(height: shelfHeight)
        }
    }

    // MARK: - Spacious Card (Large Clear Thumbnail + 2-Line Title + Clear Remove Button)

    private func spaciousShelfCard(_ item: ShelfItem) -> some View {
        let hovered = hoveredID == item.id
        return VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                itemThumbnail(item, size: 46)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                    .overlay(
                        DraggableShelfItemOverlay(
                            item: item,
                            dragIconProvider: { model.icon(for: item) },
                            onDoubleClick: { model.openItem(item) },
                            onDragStateChanged: onDragStateChanged,
                            contextMenuBuilder: { buildContextMenu(for: item) }
                        )
                    )

                removeButton(for: item, hovered: hovered)
            }

            Text(item.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.white.opacity(0.94))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity)
                .overlay(
                    DraggableShelfItemOverlay(
                        item: item,
                        dragIconProvider: { model.icon(for: item) },
                        onDoubleClick: { model.openItem(item) },
                        onDragStateChanged: onDragStateChanged,
                        contextMenuBuilder: { buildContextMenu(for: item) }
                    )
                )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 96)
        .background(hovered ? Color.white.opacity(0.20) : Color.white.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.white.opacity(hovered ? 0.36 : 0.16), lineWidth: 0.9)
        )
        .onHover { isOver in
            hoveredID = isOver ? item.id : (hoveredID == item.id ? nil : hoveredID)
        }
    }

    // MARK: - Compact Card (When Resized Smaller)

    private func compactShelfCard(_ item: ShelfItem) -> some View {
        let hovered = hoveredID == item.id
        return HStack(spacing: 7) {
            HStack(spacing: 8) {
                itemThumbnail(item, size: 32)
                Text(item.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.94))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay(
                DraggableShelfItemOverlay(
                    item: item,
                    dragIconProvider: { model.icon(for: item) },
                    onDoubleClick: { model.openItem(item) },
                    onDragStateChanged: onDragStateChanged,
                    contextMenuBuilder: { buildContextMenu(for: item) }
                )
            )

            removeButton(for: item, hovered: hovered)
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(hovered ? Color.white.opacity(0.13) : Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(hovered ? 0.24 : 0.09), lineWidth: 1)
        )
        .onHover { isOver in
            hoveredID = isOver ? item.id : (hoveredID == item.id ? nil : hoveredID)
        }
    }

    @ViewBuilder
    private func itemThumbnail(_ item: ShelfItem, size: CGFloat) -> some View {
        if item.kind == .file || item.kind == .image {
            Image(nsImage: model.icon(for: item))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .shadow(color: Color.black.opacity(0.28), radius: 2.5, x: 0, y: 1.5)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(item.kind == .link ? Color.blue.opacity(0.26) : Color.purple.opacity(0.26))
                    .frame(width: size, height: size)
                Image(systemName: item.kind == .link ? "link" : "text.alignleft")
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundColor(
                        item.kind == .link
                            ? Color(red: 0.45, green: 0.82, blue: 1.0)
                            : Color(red: 0.82, green: 0.65, blue: 1.0)
                    )
            }
        }
    }

    private func removeButton(for item: ShelfItem, hovered: Bool) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) {
                model.remove(item)
            }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(hovered ? .white : .white.opacity(0.68))
                .frame(width: 20, height: 20)
                .background(
                    Circle()
                        .fill(hovered ? Color.red.opacity(0.80) : Color.white.opacity(0.14))
                )
        }
        .buttonStyle(.plain)
        .help(L10n.t(.shelfRemove, lang: config.language))
    }

    // MARK: - Vertical Resize Handle

    private var resizeDividerBar: some View {
        ZStack {
            Rectangle()
                .fill(Color.white.opacity(isResizing ? 0.18 : 0.08))
                .frame(height: 1)

            if !model.items.isEmpty {
                Capsule()
                    .fill(Color.white.opacity(isResizing ? 0.7 : 0.3))
                    .frame(width: 36, height: 3.5)
            }
        }
        .frame(height: model.items.isEmpty ? 1 : 10)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            let active = hovering && !model.items.isEmpty
            if active != isHoveringResizeBar {
                isHoveringResizeBar = active
                if active {
                    NSCursor.resizeUpDown.set()
                } else if !isResizing {
                    NSCursor.arrow.set()
                }
            }
        }
        .onChange(of: model.items.isEmpty) { isEmpty in
            if isEmpty && (isHoveringResizeBar || isResizing) {
                isHoveringResizeBar = false
                isResizing = false
                NSCursor.arrow.set()
            }
        }
        .onDisappear {
            if isHoveringResizeBar || isResizing {
                isHoveringResizeBar = false
                isResizing = false
                NSCursor.arrow.set()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    guard !model.items.isEmpty else { return }
                    if dragStartHeight == nil {
                        dragStartHeight = shelfHeight
                        isResizing = true
                    }
                    let base = dragStartHeight ?? shelfHeight
                    let proposed = base + value.translation.height
                    shelfHeight = min(max(proposed, Self.minHeight), Self.maxHeight)
                }
                .onEnded { _ in
                    dragStartHeight = nil
                    isResizing = false
                    if !isHoveringResizeBar {
                        NSCursor.arrow.set()
                    }
                }
        )
    }

    // MARK: - Drop & Context Menu

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var fileURLs: [URL] = []
        var imageDatas: [Data] = []
        var webURLs: [URL] = []
        var texts: [String] = []
        let group = DispatchGroup()
        var handledAny = false

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handledAny = true
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                    var resolved: URL?
                    if let urlData = data as? Data,
                       let rawURL = URL(dataRepresentation: urlData, relativeTo: nil) {
                        resolved = ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
                    } else if let rawURL = data as? URL {
                        resolved = ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
                    }
                    DispatchQueue.main.async {
                        if let resolved { fileURLs.append(resolved) }
                        group.leave()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.jpeg.identifier) {
                handledAny = true
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: UTType.jpeg.identifier) { data, _ in
                    DispatchQueue.main.async {
                        if let data { imageDatas.append(data) }
                        group.leave()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
                handledAny = true
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, _ in
                    DispatchQueue.main.async {
                        if let data { imageDatas.append(data) }
                        group.leave()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.tiff.identifier) {
                handledAny = true
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: UTType.tiff.identifier) { data, _ in
                    DispatchQueue.main.async {
                        if let data { imageDatas.append(data) }
                        group.leave()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                handledAny = true
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    DispatchQueue.main.async {
                        if let data { imageDatas.append(data) }
                        group.leave()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                handledAny = true
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { data, _ in
                    var webURL: URL?
                    if let urlData = data as? Data,
                       let url = URL(dataRepresentation: urlData, relativeTo: nil),
                       !url.isFileURL {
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
                handledAny = true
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
                model.addFileURLs(fileURLs)
            }
            for imgData in imageDatas {
                model.addImageData(imgData)
            }
            for url in webURLs {
                model.addWebURL(url)
            }
            for txt in texts {
                model.addText(txt)
            }
        }
        return handledAny
    }

    private func buildContextMenu(for item: ShelfItem) -> NSMenu {
        let menu = NSMenu()
        let lang = config.language

        let openTitle = item.kind == .link
            ? L10n.t(.shelfOpenLink, lang: lang)
            : L10n.t(.openItem, lang: lang)

        var actions: [(String, () -> Void)] = [
            (openTitle, { model.openItem(item) }),
            (L10n.t(.shelfCopyText, lang: lang), { model.copyItem(item) })
        ]

        if let fileURL = item.fileURL {
            actions.append((L10n.t(.airDropContextAction, lang: lang), { AirDropModel.sendNow(urls: [fileURL]) }))
            if currentFolderURL != nil {
                let saveTitle = lang == .th ? "บันทึกลงโฟลเดอร์ที่เปิดอยู่" : "Copy to Current Folder"
                actions.append((saveTitle, { onSaveToCurrentFolder(fileURL) }))
            }
        } else if let webURL = item.webURL {
            actions.append((L10n.t(.airDropContextAction, lang: lang), { AirDropModel.sendItems([webURL]) }))
        } else if let text = item.payload {
            actions.append((L10n.t(.airDropContextAction, lang: lang), { AirDropModel.sendItems([text]) }))
        }

        actions.append((L10n.t(.shelfRemove, lang: lang), { model.remove(item) }))

        for (title, closure) in actions {
            let menuItem = NSMenuItem(
                title: title,
                action: #selector(ShelfMenuProxy.invoke(_:)),
                keyEquivalent: ""
            )
            let proxy = ShelfMenuProxy(action: closure)
            menuItem.target = proxy
            menuItem.representedObject = proxy
            menu.addItem(menuItem)
        }
        return menu
    }
}

/// Native AppKit `NSDraggingSource` bridge so Shelf items (files, images, links, text)
/// can be dragged smoothly into Express Finder folders OR any external macOS app.
private struct DraggableShelfItemOverlay: NSViewRepresentable {
    let item: ShelfItem
    let dragIconProvider: () -> NSImage
    let onDoubleClick: () -> Void
    let onDragStateChanged: (Bool) -> Void
    let contextMenuBuilder: () -> NSMenu

    func makeNSView(context: Context) -> DraggableShelfNSView {
        let view = DraggableShelfNSView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: DraggableShelfNSView, context: Context) {
        nsView.item = item
        nsView.dragIconProvider = dragIconProvider
        nsView.onDoubleClick = onDoubleClick
        nsView.onDragStateChanged = onDragStateChanged
        nsView.contextMenuBuilder = contextMenuBuilder
    }
}

private final class DraggableShelfNSView: NSView, NSDraggingSource {
    var item: ShelfItem?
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
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint, let item = item else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 4 else { return }

        let writer: NSPasteboardWriting
        if let fileURL = item.fileURL {
            writer = fileURL as NSURL
        } else if let webURL = item.webURL {
            writer = webURL as NSURL
        } else if let text = item.payload {
            writer = text as NSString
        } else {
            return
        }

        didStartDrag = true
        onDragStateChanged?(true)

        let rawIcon = dragIconProvider?() ?? NSImage()
        let icon = (rawIcon.copy() as? NSImage) ?? rawIcon
        let size = CGSize(width: 48, height: 48)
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
        // Always copy when dragging out of Drop Shelf so the original source file is NEVER moved away
        // and the item can be re-dropped into any folder or app repeatedly.
        [.copy]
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

private final class ShelfMenuProxy: NSObject {
    let action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }
    @objc func invoke(_ sender: Any?) { action() }
}
