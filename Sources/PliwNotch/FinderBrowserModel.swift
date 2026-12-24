import AppKit
import Combine
import Darwin
import Foundation
import ImageIO
import PliwNotchCore
import QuickLookThumbnailing
import UniformTypeIdentifiers

enum FinderLocation: Equatable, Sendable {
    case recents
    case photos
    case directory(URL)
}

/// View model powering Express Floating Finder: directory loading, Recents aggregation,
/// thumbnail caching, instant search, sorting, pinned folders, and drop-in copy.
final class FinderBrowserModel: ObservableObject {
    @Published private(set) var items: [FileItem] = []
    @Published var searchQuery: String = "" {
        didSet { recomputeFilteredItems() }
    }
    @Published private(set) var filteredItems: [FileItem] = []
    @Published var selectedIDs: Set<String> = []
    @Published private(set) var history: NavigationHistory<FinderLocation>
    @Published private(set) var thumbnails: [String: NSImage] = [:]
    @Published private(set) var isLoading: Bool = false

    let config: PliwNotchConfig
    let homeURL: URL
    private var cancellables = Set<AnyCancellable>()
    private let workQueue = DispatchQueue(label: "com.local.pliw-notch.finder", qos: .userInitiated)
    private let thumbQueue = DispatchQueue(label: "com.local.pliw-notch.finder-thumbs", qos: .utility)
    private var inFlightThumbnails = Set<String>()
    private var thumbnailOrder: [String] = []
    private var loadGeneration: Int = 0
    private var selectionAnchorID: String?
    private var isWatchActive: Bool = false
    private var watchedPaths: [String] = []
    private var directoryWatchers: [DispatchSourceFileSystemObject] = []
    private var watchDebounceWorkItem: DispatchWorkItem?

    init(config: PliwNotchConfig) {
        self.config = config
        self.homeURL = FileManager.default.homeDirectoryForCurrentUser
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? homeURL.appendingPathComponent("Downloads", isDirectory: true)
        self.history = NavigationHistory(initial: .directory(downloads))

        config.$finderSortOrder
            .sink { [weak self] _ in self?.recomputeFilteredItems() }
            .store(in: &cancellables)
        config.$showHiddenFiles
            .sink { [weak self] _ in self?.recomputeFilteredItems() }
            .store(in: &cancellables)

        refreshCurrent()
    }

    deinit {
        stopDirectoryWatchers()
    }

    func setDirectoryWatchActive(_ active: Bool) {
        guard isWatchActive != active else { return }
        isWatchActive = active
        if active {
            rebuildDirectoryWatchers(for: history.current)
        } else {
            stopDirectoryWatchers()
        }
    }

    var currentLocation: FinderLocation { history.current }

    var currentDirectoryURL: URL? {
        if case .directory(let url) = history.current { return url }
        return nil
    }

    var breadcrumbs: [BreadcrumbComponent] {
        guard let dir = currentDirectoryURL else { return [] }
        return BreadcrumbComponent.build(for: dir, homeDirectory: homeURL)
    }

    func url(for quick: QuickLocationID) -> URL? {
        let fm = FileManager.default
        switch quick {
        case .recents:
            return nil
        case .desktop:
            return fm.urls(for: .desktopDirectory, in: .userDomainMask).first
        case .downloads:
            return fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
        case .documents:
            return fm.urls(for: .documentDirectory, in: .userDomainMask).first
        case .home:
            return homeURL
        }
    }

    func openQuickLocation(_ quick: QuickLocationID) {
        if quick == .recents {
            navigate(to: .recents)
        } else if let target = url(for: quick) {
            navigate(to: .directory(target))
        }
    }

    func navigate(to location: FinderLocation) {
        searchQuery = ""
        selectedIDs.removeAll()
        history.navigate(to: location)
        refreshCurrent()
    }

    func navigate(to directory: URL) {
        navigate(to: .directory(directory))
    }

    func goBack() {
        guard history.goBack() != nil else { return }
        searchQuery = ""
        selectedIDs.removeAll()
        refreshCurrent()
    }

    func goForward() {
        guard history.goForward() != nil else { return }
        searchQuery = ""
        selectedIDs.removeAll()
        refreshCurrent()
    }

    func refreshCurrent() {
        if isWatchActive {
            rebuildDirectoryWatchers(for: history.current)
        }
        loadGeneration += 1
        let gen = loadGeneration
        let target = history.current
        isLoading = true

        workQueue.async { [weak self] in
            guard let self = self else { return }
            let loaded: [FileItem]
            switch target {
            case .recents:
                loaded = self.loadRecents()
            case .photos:
                loaded = []
            case .directory(let url):
                loaded = self.loadDirectory(url)
            }

            DispatchQueue.main.async {
                guard self.loadGeneration == gen else { return }
                self.items = loaded
                self.isLoading = false
                self.recomputeFilteredItems()
            }
        }
    }

    func select(_ item: FileItem, additive: Bool, range: Bool = false) {
        if range, let anchor = selectionAnchorID,
           let anchorIdx = filteredItems.firstIndex(where: { $0.id == anchor }),
           let targetIdx = filteredItems.firstIndex(where: { $0.id == item.id }) {
            let lower = min(anchorIdx, targetIdx)
            let upper = max(anchorIdx, targetIdx)
            let rangeIDs = Set(filteredItems[lower...upper].map(\.id))
            if additive {
                selectedIDs.formUnion(rangeIDs)
            } else {
                selectedIDs = rangeIDs
            }
            return
        }

        if additive {
            if selectedIDs.contains(item.id) {
                selectedIDs.remove(item.id)
            } else {
                selectedIDs.insert(item.id)
            }
            selectionAnchorID = item.id
        } else {
            selectedIDs = [item.id]
            selectionAnchorID = item.id
        }
    }

    func selectAll() {
        selectedIDs = Set(filteredItems.map(\.id))
        selectionAnchorID = filteredItems.first?.id
    }

    func clearSelection() {
        selectedIDs.removeAll()
        selectionAnchorID = nil
    }

    func updateMarqueeSelection(intersectingIDs: Set<String>, baseSelection: Set<String>, additive: Bool) {
        if additive {
            selectedIDs = baseSelection.union(intersectingIDs)
        } else {
            selectedIDs = intersectingIDs
        }
    }

    func urlsForDrag(startingFrom item: FileItem) -> [URL] {
        if selectedIDs.contains(item.id) && selectedIDs.count > 1 {
            return filteredItems.filter { selectedIDs.contains($0.id) }.map(\.url)
        }
        return [item.url]
    }

    func selectedItems(fallback item: FileItem? = nil) -> [FileItem] {
        if let item, selectedIDs.contains(item.id) {
            return filteredItems.filter { selectedIDs.contains($0.id) }
        }
        if let item {
            return [item]
        }
        return filteredItems.filter { selectedIDs.contains($0.id) }
    }

    /// Safely moves files/folders to the macOS Trash using FileManager.trashItem
    /// (works reliably in-process without requiring Finder Automation / AppleEvents permission).
    func moveToTrash(urls: [URL]) {
        let existing = urls
            .map { (($0 as NSURL).filePathURL ?? $0).standardizedFileURL }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else {
            refreshCurrent()
            return
        }

        workQueue.async { [weak self] in
            let fm = FileManager.default
            var trashedPaths = Set<String>()
            var fallbackURLs: [URL] = []

            for url in existing {
                do {
                    try fm.trashItem(at: url, resultingItemURL: nil)
                    trashedPaths.insert(url.path)
                } catch {
                    fallbackURLs.append(url)
                }
            }

            if !fallbackURLs.isEmpty {
                let scriptError = self?.trashViaFinderAppleScript(urls: fallbackURLs)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    for url in fallbackURLs where !FileManager.default.fileExists(atPath: url.path) {
                        trashedPaths.insert(url.path)
                    }
                    self.selectedIDs.subtract(trashedPaths)
                    if let anchor = self.selectionAnchorID, trashedPaths.contains(anchor) {
                        self.selectionAnchorID = nil
                    }
                    self.refreshCurrent()

                    if let scriptError {
                        self.presentTrashErrorAlert(message: scriptError)
                    }
                }
                return
            }

            DispatchQueue.main.async {
                guard let self = self else { return }
                self.selectedIDs.subtract(trashedPaths)
                if let anchor = self.selectionAnchorID, trashedPaths.contains(anchor) {
                    self.selectionAnchorID = nil
                }
                self.refreshCurrent()
            }
        }
    }

    /// Asks Finder via AppleScript to move items to Trash — properly triggers macOS's native
    /// "Pliw Notch wants access to control Finder" Automation prompt on first use.
    private func trashViaFinderAppleScript(urls: [URL]) -> String? {
        let posixItems = urls.map { url -> String in
            let escaped = url.path
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "(POSIX file \"\(escaped)\")"
        }.joined(separator: ", ")

        let source = "tell application \"Finder\" to delete {\(posixItems)}"
        var errorDict: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            return "Could not create Finder script."
        }
        script.executeAndReturnError(&errorDict)
        if let err = errorDict {
            return (err[NSAppleScript.errorBriefMessage] as? String)
                ?? (err[NSAppleScript.errorMessage] as? String)
                ?? "Finder automation denied."
        }
        return nil
    }

    private func presentTrashErrorAlert(message: String) {
        let lang = config.language
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = lang == .th
            ? "ไม่สามารถย้ายไฟล์ไปที่ถังขยะได้"
            : "Could Not Move Item to Trash"
        alert.informativeText = lang == .th
            ? "\(message)\n\nกรุณาอนุญาตสิทธิ์ให้ Pliw Notch ใน การตั้งค่าระบบ → ความเป็นส่วนตัวและความปลอดภัย → การทำงานอัตโนมัติ (Finder)"
            : "\(message)\n\nPlease allow Pliw Notch in System Settings → Privacy & Security → Automation (Finder)."
        alert.addButton(withTitle: lang == .th ? "เปิดการตั้งค่าสิทธิ์" : "Open Privacy Settings")
        alert.addButton(withTitle: lang == .th ? "ตกลง" : "OK")
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    func moveSelectedToTrash(fallback item: FileItem? = nil) {
        let targets = selectedItems(fallback: item)
        guard !targets.isEmpty else { return }

        let lang = config.language
        let alert = NSAlert()
        alert.alertStyle = .warning
        if targets.count == 1, let only = targets.first {
            alert.messageText = lang == .th
                ? "ย้าย “\(only.name)” ไปที่ถังขยะหรือไม่?"
                : "Move “\(only.name)” to Trash?"
        } else {
            alert.messageText = lang == .th
                ? "ย้าย \(targets.count) รายการไปที่ถังขยะหรือไม่?"
                : "Move \(targets.count) items to Trash?"
        }
        alert.informativeText = L10n.t(.moveToTrashConfirmDesc, lang: lang)

        let confirmBtn = alert.addButton(withTitle: L10n.t(.moveToTrash, lang: lang))
        if #available(macOS 11.0, *) {
            confirmBtn.hasDestructiveAction = true
        }
        alert.addButton(withTitle: L10n.t(.cancel, lang: lang))
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        moveToTrash(urls: targets.map(\.url))
    }

    func openItem(_ item: FileItem) {
        if item.isDirectory {
            navigate(to: item.url)
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    func revealInFinder(_ item: FileItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func copyFileToPasteboard(_ item: FileItem) {
        let urls = urlsForDrag(startingFrom: item)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
    }

    func copyPathToPasteboard(_ item: FileItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(item.url.path, forType: .string)
    }

    func handleDroppedFiles(_ urls: [URL], into destination: URL? = nil) {
        guard let destinationDir = (destination ?? currentDirectoryURL)?.standardizedFileURL else { return }
        let fm = FileManager.default
        workQueue.async { [weak self] in
            for rawURL in urls {
                let sourceURL = ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
                let targetName = sourceURL.lastPathComponent
                let destURL = destinationDir.appendingPathComponent(targetName).standardizedFileURL
                if sourceURL.path == destURL.path {
                    continue
                }
                // Skip if a file with the same name already exists in the destination folder
                if fm.fileExists(atPath: destURL.path) {
                    continue
                }
                try? fm.copyItem(at: sourceURL, to: destURL)
            }
            DispatchQueue.main.async {
                self?.refreshCurrent()
            }
        }
    }

    func icon(for item: FileItem) -> NSImage {
        if let cached = thumbnails[item.id] {
            return cached
        }
        let fallback = NSWorkspace.shared.icon(forFile: item.url.path)
        requestThumbnailIfNeeded(for: item)
        return fallback
    }

    // MARK: - Private Loading

    private func recomputeFilteredItems() {
        let sortOrder: FinderSortOrder = (history.current == .recents)
            ? .dateModifiedDescending
            : config.finderSortOrder
        filteredItems = FinderFiltering.filterAndSort(
            items: items,
            query: searchQuery,
            showHidden: config.showHiddenFiles,
            sortOrder: sortOrder
        )
    }

    private func loadDirectory(_ url: URL) -> [FileItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isHiddenKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .isPackageKey
        ]
        guard let urls = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: []) else {
            return []
        }

        return urls.compactMap { fileURL -> FileItem? in
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            let isPackage = values?.isPackage ?? false
            let isDir = (values?.isDirectory ?? false) && !isPackage
            let isHidden = values?.isHidden ?? fileURL.lastPathComponent.hasPrefix(".")
            let size = Int64(values?.fileSize ?? 0)
            let modified = values?.contentModificationDate ?? .distantPast
            return FileItem(
                url: fileURL,
                isDirectory: isDir,
                isHidden: isHidden,
                fileSize: size,
                modifiedDate: modified
            )
        }
    }

    private func loadRecents() -> [FileItem] {
        let roots: [URL] = [
            url(for: .desktop),
            url(for: .downloads),
            url(for: .documents)
        ].compactMap { $0 }

        var collected: [FileItem] = []
        for root in roots {
            collected.append(contentsOf: loadDirectory(root).filter { !$0.isHidden })
        }
        collected.sort { $0.modifiedDate > $1.modifiedDate }
        return Array(collected.prefix(60))
    }

    private func requestThumbnailIfNeeded(for item: FileItem) {
        guard !item.isDirectory, !inFlightThumbnails.contains(item.id) else { return }

        let ext = item.fileExtension
        let utType = UTType(filenameExtension: ext)
        let isImage = (utType?.conforms(to: .image) == true) || Self.extraImageExtensions.contains(ext)
        let isQuickLookMedia = Self.quickLookMediaExtensions.contains(ext)
        guard isImage || isQuickLookMedia else { return }

        inFlightThumbnails.insert(item.id)

        if isImage {
            let url = item.url
            let id = item.id
            thumbQueue.async { [weak self] in
                if let decoded = Self.decodeImageThumbnail(at: url, maxPixelSize: 192) {
                    DispatchQueue.main.async {
                        self?.storeThumbnail(decoded, for: id)
                    }
                    return
                }
                DispatchQueue.main.async {
                    self?.requestQuickLookThumbnail(for: id, url: url, allowNSImageFallback: true)
                }
            }
        } else {
            requestQuickLookThumbnail(for: item.id, url: item.url, allowNSImageFallback: false)
        }
    }

    private func requestQuickLookThumbnail(for id: String, url: URL, allowNSImageFallback: Bool) {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 96, height: 96),
            scale: NSScreen.main?.backingScaleFactor ?? 2.0,
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            if let image = rep?.nsImage {
                DispatchQueue.main.async {
                    self?.storeThumbnail(image, for: id)
                }
                return
            }
            if allowNSImageFallback, let fallbackImg = NSImage(contentsOf: url) {
                DispatchQueue.main.async {
                    self?.storeThumbnail(fallbackImg, for: id)
                }
                return
            }
            DispatchQueue.main.async {
                self?.inFlightThumbnails.remove(id)
            }
        }
    }

    private func storeThumbnail(_ image: NSImage, for id: String) {
        inFlightThumbnails.remove(id)
        if thumbnails[id] == nil {
            thumbnailOrder.append(id)
        }
        thumbnails[id] = image
        if thumbnailOrder.count > 240 {
            let evictCount = min(40, thumbnailOrder.count - 200)
            let evicted = thumbnailOrder.prefix(evictCount)
            for key in evicted {
                thumbnails.removeValue(forKey: key)
            }
            thumbnailOrder.removeFirst(evictCount)
        }
    }

    // MARK: - Live Directory File System Watcher

    private func targetWatchURLs(for location: FinderLocation) -> [URL] {
        switch location {
        case .directory(let url):
            return [url.standardizedFileURL]
        case .recents:
            return [url(for: .desktop), url(for: .downloads), url(for: .documents)]
                .compactMap { $0?.standardizedFileURL }
        case .photos:
            return []
        }
    }

    private func rebuildDirectoryWatchers(for location: FinderLocation) {
        let urls = targetWatchURLs(for: location)
        let paths = urls.map(\.path)
        guard paths != watchedPaths else { return }

        stopDirectoryWatchers()
        watchedPaths = paths

        for path in paths {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }

            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .attrib, .extend],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                self?.scheduleWatchRefresh()
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            directoryWatchers.append(source)
        }
    }

    private func scheduleWatchRefresh() {
        watchDebounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.isWatchActive else { return }
            self.refreshCurrent()
        }
        watchDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func stopDirectoryWatchers() {
        watchDebounceWorkItem?.cancel()
        watchDebounceWorkItem = nil
        watchedPaths = []
        for source in directoryWatchers {
            source.cancel()
        }
        directoryWatchers.removeAll()
    }

    private static let extraImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "tif",
        "bmp", "avif", "ico", "icns", "psd", "raw", "dng", "cr2", "nef", "arw", "svg"
    ]

    private static let quickLookMediaExtensions: Set<String> = [
        "pdf", "mp4", "mov", "m4v", "mkv", "webm", "svg"
    ]

    private static func decodeImageThumbnail(at url: URL, maxPixelSize: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}
