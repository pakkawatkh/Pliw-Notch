import AppKit
import PliwNotchCore
import SwiftUI
import UniformTypeIdentifiers

/// Refined Express Floating Finder UI inside Pliw Notch.
struct ExpressFinderView: View {
    @ObservedObject var model: FinderBrowserModel
    @ObservedObject var photosModel: PhotosBrowserModel
    @ObservedObject var config: PliwNotchConfig
    let onDragStateChanged: (Bool) -> Void

    @State private var isDropTargeted = false
    @State private var hoveredItemID: String?
    @State private var dropTargetedFolderID: String?
    @State private var itemFrames: [String: CGRect] = [:]
    @State private var marqueeStart: CGPoint?
    @State private var marqueeCurrent: CGPoint?
    @State private var marqueeBaseSelection: Set<String> = []
    @State private var marqueeAdditive: Bool = false

    private var marqueeRect: CGRect? {
        guard let start = marqueeStart, let current = marqueeCurrent else { return nil }
        return CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
    }

    private let gridColumns = [
        GridItem(.adaptive(minimum: 88, maximum: 106), spacing: 10)
    ]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 146)
                .background(Color.white.opacity(0.04))

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1)

            VStack(spacing: 0) {
                if model.currentLocation == .photos {
                    PhotosGridView(
                        model: photosModel,
                        config: config,
                        onDragStateChanged: onDragStateChanged
                    )
                } else {
                    toolbar
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(height: 1)
                    fileContentArea
                    statusFooter
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers: providers)
        }
        .overlay(dropOverlay)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                SidebarLocationButton(
                    icon: "clock.arrow.circlepath",
                    tint: Color(red: 0.32, green: 0.78, blue: 1.0),
                    title: L10n.t(.recents, lang: config.language),
                    selected: model.currentLocation == .recents
                ) {
                    model.openQuickLocation(.recents)
                }
                SidebarLocationButton(
                    icon: "photo.on.rectangle.angled",
                    tint: Color(red: 1.0, green: 0.42, blue: 0.62),
                    title: L10n.t(.photos, lang: config.language),
                    selected: model.currentLocation == .photos
                ) {
                    model.navigate(to: .photos)
                }
                SidebarLocationButton(
                    icon: "menubar.dock.rectangle",
                    tint: Color(red: 0.48, green: 0.52, blue: 1.0),
                    title: L10n.t(.desktop, lang: config.language),
                    selected: isSelected(.desktop)
                ) {
                    model.openQuickLocation(.desktop)
                }
                SidebarLocationButton(
                    icon: "arrow.down.circle.fill",
                    tint: Color(red: 0.24, green: 0.84, blue: 0.58),
                    title: L10n.t(.downloads, lang: config.language),
                    selected: isSelected(.downloads)
                ) {
                    model.openQuickLocation(.downloads)
                }
                SidebarLocationButton(
                    icon: "doc.text.fill",
                    tint: Color(red: 0.72, green: 0.48, blue: 1.0),
                    title: L10n.t(.documents, lang: config.language),
                    selected: isSelected(.documents)
                ) {
                    model.openQuickLocation(.documents)
                }
                SidebarLocationButton(
                    icon: "house.fill",
                    tint: Color(red: 1.0, green: 0.68, blue: 0.28),
                    title: L10n.t(.home, lang: config.language),
                    selected: isSelected(.home)
                ) {
                    model.openQuickLocation(.home)
                }

                if !config.pinnedFolderPaths.isEmpty {
                    Text(L10n.t(.pinnedFolders, lang: config.language).uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.6)
                        .foregroundColor(.white.opacity(0.38))
                        .padding(.horizontal, 10)
                        .padding(.top, 12)
                        .padding(.bottom, 3)

                    ForEach(config.pinnedFolderPaths, id: \.self) { path in
                        let url = URL(fileURLWithPath: path, isDirectory: true)
                        SidebarLocationButton(
                            icon: "folder.fill",
                            tint: Color(red: 0.35, green: 0.72, blue: 1.0),
                            title: url.lastPathComponent,
                            selected: model.currentDirectoryURL?.standardizedFileURL.path == url.standardizedFileURL.path
                        ) {
                            model.navigate(to: url)
                        }
                        .contextMenu {
                            Button(L10n.t(.unpinFolder, lang: config.language)) {
                                config.unpinFolder(path: path)
                            }
                        }
                    }
                }

                Spacer(minLength: 10)

                if let currentDir = model.currentDirectoryURL,
                   !config.pinnedFolderPaths.contains(currentDir.path) {
                    Button {
                        config.pinFolder(path: currentDir.path)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 11))
                            Text(L10n.t(.pinCurrentFolder, lang: config.language))
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundColor(.white.opacity(0.62))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
            .padding(10)
        }
    }

    private func isSelected(_ quick: QuickLocationID) -> Bool {
        guard let target = model.url(for: quick),
              let current = model.currentDirectoryURL else { return false }
        return target.standardizedFileURL.path == current.standardizedFileURL.path
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 6) {
            // Back / Forward
            HStack(spacing: 2) {
                Button { model.goBack() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(model.history.canGoBack ? 0.08 : 0.0))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!model.history.canGoBack)
                .opacity(model.history.canGoBack ? 0.92 : 0.28)

                Button { model.goForward() } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(model.history.canGoForward ? 0.08 : 0.0))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!model.history.canGoForward)
                .opacity(model.history.canGoForward ? 0.92 : 0.28)
            }

            // Breadcrumbs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    if model.currentLocation == .recents {
                        Text(L10n.t(.recents, lang: config.language))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.92))
                    } else {
                        ForEach(Array(model.breadcrumbs.enumerated()), id: \.element.id) { idx, crumb in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundColor(.white.opacity(0.3))
                            }
                            Button {
                                model.navigate(to: crumb.url)
                            } label: {
                                Text(crumb.title)
                                    .font(.system(size: 11.5, weight: idx == model.breadcrumbs.count - 1 ? .semibold : .regular))
                                    .foregroundColor(idx == model.breadcrumbs.count - 1 ? .white : .white.opacity(0.65))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(
                                        idx == model.breadcrumbs.count - 1
                                            ? Color.white.opacity(0.08)
                                            : Color.clear
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Frosted Pill Search Box
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.48))
                TextField(
                    L10n.t(.searchPlaceholder, lang: config.language),
                    text: $model.searchQuery
                )
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .frame(width: 112)

                if !model.searchQuery.isEmpty {
                    Button { model.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.08))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8))

            // Sort menu
            Menu {
                Button(L10n.t(.sortByDate, lang: config.language)) {
                    config.finderSortOrder = .dateModifiedDescending
                }
                Button(L10n.t(.sortByName, lang: config.language)) {
                    config.finderSortOrder = .nameAscending
                }
                Button(L10n.t(.sortByKind, lang: config.language)) {
                    config.finderSortOrder = .kindAscending
                }
                Divider()
                Toggle(L10n.t(.showHiddenFiles, lang: config.language), isOn: $config.showHiddenFiles)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Grid / List toggle
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    config.finderViewMode = (config.finderViewMode == .grid) ? .list : .grid
                }
            } label: {
                Image(systemName: config.finderViewMode == .grid ? "list.bullet" : "square.grid.2x2")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.82))
                    .frame(width: 26, height: 24)
                    .background(Color.white.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(
                L10n.t(
                    config.finderViewMode == .grid ? .listView : .gridView,
                    lang: config.language
                )
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    // MARK: - Content Area

    @ViewBuilder
    private var fileContentArea: some View {
        if model.filteredItems.isEmpty && !model.isLoading {
            VStack(spacing: 10) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.system(size: 30, weight: .light))
                    .foregroundColor(.white.opacity(0.26))
                Text(L10n.t(.emptyFolder, lang: config.language))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.45))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            model.clearSelection()
                        }
                        .gesture(marqueeDragGesture)

                    if config.finderViewMode == .grid {
                        LazyVGrid(columns: gridColumns, spacing: 10) {
                            ForEach(model.filteredItems) { item in
                                fileGridTile(item)
                                    .background(itemFrameReader(for: item.id))
                            }
                        }
                        .padding(12)
                    } else {
                        LazyVStack(spacing: 3) {
                            ForEach(model.filteredItems) { item in
                                fileListRow(item)
                                    .background(itemFrameReader(for: item.id))
                            }
                        }
                        .padding(10)
                    }

                    if let rect = marqueeRect, rect.width > 2 || rect.height > 2 {
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.18))
                            .overlay(
                                Rectangle()
                                    .strokeBorder(Color.accentColor.opacity(0.80), lineWidth: 1)
                            )
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
                .coordinateSpace(name: "finderContent")
                .onPreferenceChange(FinderItemFramePreferenceKey.self) { frames in
                    itemFrames = frames
                }
            }
        }
    }

    private func tileBackground(selected: Bool, hovered: Bool, dropTargeted: Bool) -> Color {
        if dropTargeted { return Color(red: 0.25, green: 0.74, blue: 1.0).opacity(0.36) }
        if selected { return Color.accentColor.opacity(0.38) }
        if hovered { return Color.white.opacity(0.16) }
        return Color.white.opacity(0.07)
    }

    private func tileBorder(selected: Bool, hovered: Bool, dropTargeted: Bool) -> Color {
        if dropTargeted { return Color(red: 0.40, green: 0.85, blue: 1.0) }
        if selected { return Color.accentColor.opacity(0.85) }
        if hovered { return Color.white.opacity(0.28) }
        return Color.white.opacity(0.11)
    }

    private func folderDropBinding(for item: FileItem) -> Binding<Bool> {
        Binding(
            get: { dropTargetedFolderID == item.id },
            set: { targeted in
                guard item.isDirectory else { return }
                dropTargetedFolderID = targeted ? item.id : (dropTargetedFolderID == item.id ? nil : dropTargetedFolderID)
            }
        )
    }

    private func fileGridTile(_ item: FileItem) -> some View {
        let selected = model.selectedIDs.contains(item.id)
        let hovered = hoveredItemID == item.id
        let isFolderDropTarget = dropTargetedFolderID == item.id
        return VStack(spacing: 6) {
            Image(nsImage: model.icon(for: item))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .shadow(color: Color.black.opacity(0.28), radius: 3, x: 0, y: 2)

            Text(item.name)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundColor(.white.opacity(selected ? 1.0 : 0.9))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 90)
        .background(tileBackground(selected: selected, hovered: hovered, dropTargeted: isFolderDropTarget))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    tileBorder(selected: selected, hovered: hovered, dropTargeted: isFolderDropTarget),
                    lineWidth: isFolderDropTarget ? 1.8 : 1
                )
        )
        .onHover { isOver in
            hoveredItemID = isOver ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
        }
        .onDrop(of: [.fileURL], isTargeted: folderDropBinding(for: item)) { providers in
            guard item.isDirectory else { return false }
            return handleFileDrop(providers: providers, destination: item.url)
        }
        .overlay(dragOverlay(for: item))
    }

    private func fileListRow(_ item: FileItem) -> some View {
        let selected = model.selectedIDs.contains(item.id)
        let hovered = hoveredItemID == item.id
        let isFolderDropTarget = dropTargetedFolderID == item.id
        let rowBg: Color = isFolderDropTarget
            ? Color(red: 0.25, green: 0.74, blue: 1.0).opacity(0.30)
            : (selected ? Color.accentColor.opacity(0.32) : (hovered ? Color.white.opacity(0.07) : .clear))

        return HStack(spacing: 9) {
            Image(nsImage: model.icon(for: item))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            Text(item.name)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundColor(.white.opacity(0.94))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            if !item.isDirectory {
                Text(FinderFiltering.formattedByteCount(item.fileSize))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.white.opacity(0.45))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(rowBg)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { isOver in
            hoveredItemID = isOver ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
        }
        .onDrop(of: [.fileURL], isTargeted: folderDropBinding(for: item)) { providers in
            guard item.isDirectory else { return false }
            return handleFileDrop(providers: providers, destination: item.url)
        }
        .overlay(dragOverlay(for: item))
    }

    private func itemFrameReader(for id: String) -> some View {
        GeometryReader { geo in
            Color.clear.preference(
                key: FinderItemFramePreferenceKey.self,
                value: [id: geo.frame(in: .named("finderContent"))]
            )
        }
    }

    private var marqueeDragGesture: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("finderContent"))
            .onChanged { value in
                if marqueeStart == nil {
                    marqueeStart = value.startLocation
                    marqueeBaseSelection = model.selectedIDs
                    marqueeAdditive = NSEvent.modifierFlags.contains(.command)
                }
                marqueeCurrent = value.location
                guard let rect = marqueeRect else { return }
                var hitIDs = Set<String>()
                for (id, frame) in itemFrames where frame.intersects(rect) {
                    hitIDs.insert(id)
                }
                model.updateMarqueeSelection(
                    intersectingIDs: hitIDs,
                    baseSelection: marqueeBaseSelection,
                    additive: marqueeAdditive
                )
            }
            .onEnded { _ in
                marqueeStart = nil
                marqueeCurrent = nil
                marqueeBaseSelection = []
                marqueeAdditive = false
            }
    }

    private func dragOverlay(for item: FileItem) -> some View {
        DraggableFileOverlay(
            item: item,
            isSelected: model.selectedIDs.contains(item.id),
            dragURLsProvider: { model.urlsForDrag(startingFrom: item) },
            dragIconProvider: { model.icon(for: item) },
            onSelect: { additive, range in model.select(item, additive: additive, range: range) },
            onDoubleClick: { model.openItem(item) },
            onDragStateChanged: onDragStateChanged,
            onDraggedToTrash: { urls in model.moveToTrash(urls: urls) },
            onDragCompleted: { model.refreshCurrent() },
            contextMenuBuilder: { buildContextMenu(for: item) }
        )
    }

    private func buildContextMenu(for item: FileItem) -> NSMenu {
        let menu = NSMenu()
        let lang = config.language

        let openItem = NSMenuItem(
            title: L10n.t(.openItem, lang: lang),
            action: #selector(ContextMenuProxy.handleAction(_:)),
            keyEquivalent: ""
        )
        let revealItem = NSMenuItem(
            title: L10n.t(.revealInFinder, lang: lang),
            action: #selector(ContextMenuProxy.handleAction(_:)),
            keyEquivalent: ""
        )
        let copyFileItem = NSMenuItem(
            title: L10n.t(.copyFile, lang: lang),
            action: #selector(ContextMenuProxy.handleAction(_:)),
            keyEquivalent: ""
        )
        let copyPathItem = NSMenuItem(
            title: L10n.t(.copyPath, lang: lang),
            action: #selector(ContextMenuProxy.handleAction(_:)),
            keyEquivalent: ""
        )

        let actions: [(NSMenuItem, () -> Void)] = [
            (openItem, { model.openItem(item) }),
            (revealItem, { model.revealInFinder(item) }),
            (copyFileItem, { model.copyFileToPasteboard(item) }),
            (copyPathItem, { model.copyPathToPasteboard(item) })
        ]

        for (menuItem, closure) in actions {
            let proxy = ContextMenuProxy(action: closure)
            menuItem.target = proxy
            menuItem.representedObject = proxy
            menu.addItem(menuItem)
        }

        let airDropItem = NSMenuItem(
            title: L10n.t(.airDropContextAction, lang: lang),
            action: #selector(ContextMenuProxy.handleAction(_:)),
            keyEquivalent: ""
        )
        let airDropProxy = ContextMenuProxy {
            AirDropModel.sendNow(urls: model.urlsForDrag(startingFrom: item))
        }
        airDropItem.target = airDropProxy
        airDropItem.representedObject = airDropProxy
        menu.addItem(airDropItem)

        if item.isDirectory {
            menu.addItem(.separator())
            let isPinned = config.pinnedFolderPaths.contains(item.url.path)
            let pinItem = NSMenuItem(
                title: L10n.t(isPinned ? .unpinFolder : .pinCurrentFolder, lang: lang),
                action: #selector(ContextMenuProxy.handleAction(_:)),
                keyEquivalent: ""
            )
            let proxy = ContextMenuProxy {
                if isPinned {
                    config.unpinFolder(path: item.url.path)
                } else {
                    config.pinFolder(path: item.url.path)
                }
            }
            pinItem.target = proxy
            pinItem.representedObject = proxy
            menu.addItem(pinItem)
        }

        menu.addItem(.separator())
        let targets = model.selectedItems(fallback: item)
        let trashBase = L10n.t(.moveToTrash, lang: lang)
        let trashTitle = targets.count > 1 ? "\(trashBase) (\(targets.count))" : trashBase
        let trashItem = NSMenuItem(
            title: trashTitle,
            action: #selector(ContextMenuProxy.handleAction(_:)),
            keyEquivalent: ""
        )
        let trashProxy = ContextMenuProxy {
            model.moveSelectedToTrash(fallback: item)
        }
        trashItem.target = trashProxy
        trashItem.representedObject = trashProxy
        menu.addItem(trashItem)

        return menu
    }

    // MARK: - Footer & Drop Overlay

    private var statusFooter: some View {
        HStack(spacing: 8) {
            if !model.selectedIDs.isEmpty {
                Text("\(model.selectedIDs.count) \(L10n.t(.selectedCount, lang: config.language))")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(red: 0.45, green: 0.82, blue: 1.0))

                Button {
                    model.moveSelectedToTrash()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "trash")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(L10n.t(.moveToTrash, lang: config.language))
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundColor(.red.opacity(0.92))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.red.opacity(0.14))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Text("\(model.filteredItems.count) \(L10n.t(.itemsCount, lang: config.language))")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.42))
            }
            Spacer()
            if let dir = model.currentDirectoryURL {
                Button {
                    NSWorkspace.shared.open(dir)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 10))
                        Text(L10n.t(.revealInFinder, lang: config.language))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.58))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.white.opacity(0.05))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.02))
    }

    @ViewBuilder
    private var dropOverlay: some View {
        if isDropTargeted && model.currentDirectoryURL != nil {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                .background(Color.accentColor.opacity(0.14))
                .overlay(
                    Text(L10n.t(.dropToCopyHint, lang: config.language))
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

    private func handleFileDrop(providers: [NSItemProvider], destination: URL? = nil) -> Bool {
        let targetDir = destination ?? model.currentDirectoryURL
        guard targetDir != nil else { return false }
        var collected: [URL] = []
        let group = DispatchGroup()

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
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
                    if let resolved {
                        collected.append(resolved)
                    }
                    group.leave()
                }
            }
        }

        group.notify(queue: .main) {
            if !collected.isEmpty {
                model.handleDroppedFiles(collected, into: targetDir)
            }
        }
        return true
    }
}

private struct SidebarLocationButton: View {
    let icon: String
    let tint: Color
    let title: String
    let selected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(selected ? .white : tint)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundColor(selected ? .white : .white.opacity(0.84))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                selected
                    ? Color.accentColor.opacity(0.34)
                    : (isHovered ? Color.white.opacity(0.06) : Color.clear)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct FinderItemFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private final class ContextMenuProxy: NSObject {
    let action: () -> Void
    init(action: @escaping () -> Void) {
        self.action = action
    }
    @objc func handleAction(_ sender: Any?) {
        action()
    }
}
