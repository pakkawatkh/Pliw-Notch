import AppKit
import Foundation
import ImageIO
import PliwNotchCore
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Observable store for the Pliw Notch Drop Shelf.
/// Persists items in UserDefaults and stores dropped raw images as PNG files in Application Support
/// so they can be dragged straight back out into any macOS app.
final class ShelfModel: ObservableObject {
    private static let storageKey = "pliwNotch.shelfItems.v1"

    @Published private(set) var items: [ShelfItem] = []
    @Published private(set) var thumbnails: [UUID: NSImage] = [:]

    private var logic: ShelfStoreLogic
    private let defaults: UserDefaults
    private let shelfMediaDirectory: URL
    private let thumbQueue = DispatchQueue(label: "com.local.pliw-notch.shelf-thumbs", qos: .utility)
    private var inFlightThumbnails = Set<UUID>()
    private let promiseQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.local.pliw-notch.file-promises"
        q.qualityOfService = .userInitiated
        return q
    }()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.shelfMediaDirectory = appSupport
            .appendingPathComponent("PliwNotch", isDirectory: true)
            .appendingPathComponent("Shelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: shelfMediaDirectory, withIntermediateDirectories: true)

        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([ShelfItem].self, from: data) {
            // Keep only existing files/images plus valid links & text
            let valid = decoded.filter { item in
                if let path = item.filePath {
                    return FileManager.default.fileExists(atPath: path)
                }
                return true
            }
            self.logic = ShelfStoreLogic(items: valid)
        } else {
            self.logic = ShelfStoreLogic()
        }
        self.items = logic.items
    }

    @discardableResult
    func ingest(pasteboard: NSPasteboard) -> Bool {
        var addedAny = false

        // 1. File URLs (highest priority)
        if let fileURLs = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !fileURLs.isEmpty {
            for rawURL in fileURLs {
                let url = ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
                let item = ShelfItem(
                    kind: .file,
                    title: url.lastPathComponent,
                    filePath: url.path
                )
                logic.add(item)
                addedAny = true
            }
            if addedAny {
                persistAndPublish()
                return true
            }
        }

        if let filenames = pasteboard.propertyList(
            forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")
        ) as? [String], !filenames.isEmpty {
            for path in filenames {
                let url = URL(fileURLWithPath: path).standardizedFileURL
                let item = ShelfItem(
                    kind: .file,
                    title: url.lastPathComponent,
                    filePath: url.path
                )
                logic.add(item)
                addedAny = true
            }
            if addedAny {
                persistAndPublish()
                return true
            }
        }

        // 2. File Promises (used by LINE, Mail, Apple Photos, Slack, Telegram, etc.)
        if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !promises.isEmpty {
            for receiver in promises {
                receiver.receivePromisedFiles(
                    atDestination: shelfMediaDirectory,
                    options: [:],
                    operationQueue: promiseQueue
                ) { [weak self] fileURL, error in
                    guard error == nil, let self = self else { return }
                    DispatchQueue.main.async {
                        let item = ShelfItem(
                            kind: .image,
                            title: fileURL.lastPathComponent,
                            filePath: fileURL.path
                        )
                        self.logic.add(item)
                        self.persistAndPublish()
                    }
                }
            }
            return true
        }

        // 3. Raw dragged images (preserve exact original bytes & extension — zero re-encoding)
        let rawImageTypes: [(NSPasteboard.PasteboardType, String)] = [
            (NSPasteboard.PasteboardType("public.heic"), "heic"),
            (NSPasteboard.PasteboardType("public.heif"), "heif"),
            (NSPasteboard.PasteboardType("public.jpeg"), "jpg"),
            (.png, "png"),
            (NSPasteboard.PasteboardType("com.compuserve.gif"), "gif"),
            (NSPasteboard.PasteboardType("org.webmproject.webp"), "webp")
        ]
        for (pbType, ext) in rawImageTypes {
            if let data = pasteboard.data(forType: pbType), !data.isEmpty {
                if let savedURL = saveRawData(data, ext: ext) {
                    let item = ShelfItem(kind: .image, title: savedURL.lastPathComponent, filePath: savedURL.path)
                    logic.add(item)
                    persistAndPublish()
                    return true
                }
            }
        }
        if let tiffData = pasteboard.data(forType: .tiff), !tiffData.isEmpty {
            if let savedURL = saveRawData(tiffData, ext: "tiff") {
                let item = ShelfItem(kind: .image, title: savedURL.lastPathComponent, filePath: savedURL.path)
                logic.add(item)
                persistAndPublish()
                return true
            }
        } else if let nsImage = NSImage(pasteboard: pasteboard),
                  let tiff = nsImage.tiffRepresentation {
            if let savedURL = saveRawData(tiff, ext: "tiff") {
                let item = ShelfItem(kind: .image, title: savedURL.lastPathComponent, filePath: savedURL.path)
                logic.add(item)
                persistAndPublish()
                return true
            }
        }

        // 3. Web URLs
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           let first = urls.first, !first.isFileURL {
            let title = first.host ?? first.absoluteString
            let item = ShelfItem(kind: .link, title: title, payload: first.absoluteString)
            logic.add(item)
            persistAndPublish()
            return true
        }

        // 4. Plain text
        if let text = pasteboard.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            let preview = String(text.prefix(48))
            let item = ShelfItem(kind: .text, title: preview, payload: text)
            logic.add(item)
            persistAndPublish()
            return true
        }

        return false
    }

    func addFileURLs(_ urls: [URL]) {
        for rawURL in urls {
            let url = ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
            let item = ShelfItem(kind: .file, title: url.lastPathComponent, filePath: url.path)
            logic.add(item)
        }
        persistAndPublish()
    }

    func addImageData(_ data: Data, fileExtension: String? = nil) {
        let ext = fileExtension ?? Self.detectImageExtension(for: data)
        guard let savedURL = saveRawData(data, ext: ext) else { return }
        let item = ShelfItem(kind: .image, title: savedURL.lastPathComponent, filePath: savedURL.path)
        logic.add(item)
        persistAndPublish()
    }

    private static func detectImageExtension(for data: Data) -> String {
        guard data.count >= 12 else { return "png" }
        let bytes = [UInt8](data.prefix(12))
        if bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF { return "jpg" }
        if bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 { return "png" }
        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 { return "gif" }
        if bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
            && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 { return "webp" }
        if (bytes[0] == 0x49 && bytes[1] == 0x49 && bytes[2] == 0x2A && bytes[3] == 0x00)
            || (bytes[0] == 0x4D && bytes[1] == 0x4D && bytes[2] == 0x00 && bytes[3] == 0x2A) { return "tiff" }
        if bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70 { return "heic" }
        return "png"
    }

    func addWebURL(_ url: URL) {
        let title = url.host ?? url.absoluteString
        let item = ShelfItem(kind: .link, title: title, payload: url.absoluteString)
        logic.add(item)
        persistAndPublish()
    }

    func addText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preview = String(trimmed.prefix(48))
        let item = ShelfItem(kind: .text, title: preview, payload: trimmed)
        logic.add(item)
        persistAndPublish()
    }

    func remove(_ item: ShelfItem) {
        logic.remove(id: item.id)
        thumbnails.removeValue(forKey: item.id)
        cleanupManagedImageIfNeeded(item)
        persistAndPublish()
    }

    func clearAll() {
        for item in logic.items {
            cleanupManagedImageIfNeeded(item)
        }
        logic.clear()
        thumbnails.removeAll()
        inFlightThumbnails.removeAll()
        persistAndPublish()
    }

    /// Removes any Shelf file/image references whose underlying file no longer exists on disk.
    func pruneMissingFiles() {
        let missing = logic.items.filter { item in
            guard let path = item.filePath else { return false }
            return !FileManager.default.fileExists(atPath: path)
        }
        guard !missing.isEmpty else { return }
        for item in missing {
            logic.remove(id: item.id)
            thumbnails.removeValue(forKey: item.id)
            inFlightThumbnails.remove(item.id)
        }
        persistAndPublish()
    }

    func openItem(_ item: ShelfItem) {
        if let fileURL = item.fileURL {
            NSWorkspace.shared.open(fileURL)
        } else if let webURL = item.webURL {
            NSWorkspace.shared.open(webURL)
        } else if let text = item.payload {
            copyItem(item)
            _ = text
        }
    }

    func copyItem(_ item: ShelfItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let fileURL = item.fileURL {
            pb.writeObjects([fileURL as NSURL])
        } else if let payload = item.payload {
            pb.setString(payload, forType: .string)
        }
    }

    func icon(for item: ShelfItem) -> NSImage {
        if let cached = thumbnails[item.id] {
            return cached
        }
        switch item.kind {
        case .file, .image:
            guard let url = item.fileURL else {
                return NSImage(systemSymbolName: "doc", accessibilityDescription: nil) ?? NSImage()
            }
            let fallback = NSWorkspace.shared.icon(forFile: url.path)
            requestThumbnail(for: item, url: url)
            return fallback
        case .link:
            return NSImage(systemSymbolName: "globe", accessibilityDescription: nil) ?? NSImage()
        case .text:
            return NSImage(systemSymbolName: "doc.plaintext", accessibilityDescription: nil) ?? NSImage()
        }
    }

    // MARK: - Helpers

    private func persistAndPublish() {
        self.items = logic.items
        if let data = try? JSONEncoder().encode(logic.items) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private func saveImageDataAsPNG(_ data: Data) -> URL? {
        saveRawData(data, ext: "png")
    }

    private func saveRawData(_ data: Data, ext: String) -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let filename = "Dropped-\(stamp)-\(Int.random(in: 100...999)).\(ext)"
        let url = shelfMediaDirectory.appendingPathComponent(filename)
        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private func cleanupManagedImageIfNeeded(_ item: ShelfItem) {
        guard item.kind == .image, let path = item.filePath,
              path.hasPrefix(shelfMediaDirectory.path) else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    private func requestThumbnail(for item: ShelfItem, url: URL) {
        guard !inFlightThumbnails.contains(item.id) else { return }
        inFlightThumbnails.insert(item.id)

        let ext = url.pathExtension.lowercased()
        let isImage = item.kind == .image || (UTType(filenameExtension: ext)?.conforms(to: .image) == true)

        if isImage {
            thumbQueue.async { [weak self] in
                if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 192,
                        kCGImageSourceShouldCacheImmediately: true
                    ]
                    if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                        DispatchQueue.main.async {
                            self?.inFlightThumbnails.remove(item.id)
                            self?.thumbnails[item.id] = image
                        }
                        return
                    }
                }
                DispatchQueue.main.async {
                    self?.requestQuickLookThumbnail(for: item, url: url, allowNSImageFallback: true)
                }
            }
        } else {
            requestQuickLookThumbnail(for: item, url: url, allowNSImageFallback: false)
        }
    }

    private func requestQuickLookThumbnail(for item: ShelfItem, url: URL, allowNSImageFallback: Bool) {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 96, height: 96),
            scale: NSScreen.main?.backingScaleFactor ?? 2.0,
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            if let image = rep?.nsImage {
                DispatchQueue.main.async {
                    self?.inFlightThumbnails.remove(item.id)
                    self?.thumbnails[item.id] = image
                }
                return
            }
            if allowNSImageFallback, let fallback = NSImage(contentsOf: url) {
                DispatchQueue.main.async {
                    self?.inFlightThumbnails.remove(item.id)
                    self?.thumbnails[item.id] = fallback
                }
                return
            }
            DispatchQueue.main.async {
                self?.inFlightThumbnails.remove(item.id)
            }
        }
    }
}
