import AppKit
import Foundation
import QuickLookThumbnailing

struct AirDropQueuedItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let name: String
    let isManagedTempFile: Bool

    init(id: UUID = UUID(), url: URL, isManagedTempFile: Bool = false) {
        self.id = id
        self.url = url
        self.name = url.lastPathComponent
        self.isManagedTempFile = isManagedTempFile
    }
}

/// Native macOS AirDrop launcher + staging queue model (zero extra permissions required).
final class AirDropModel: ObservableObject {
    @Published private(set) var queuedItems: [AirDropQueuedItem] = []
    @Published private(set) var thumbnails: [UUID: NSImage] = [:]

    private let tempDir: URL

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.tempDir = caches.appendingPathComponent("PliwNotchAirDrop", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    static func sendNow(urls: [URL]) {
        var expanded: [URL] = []
        for rawURL in urls {
            if rawURL.isFileURL {
                let url = ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                // For Live Photos exported from Pliw Notch, send BOTH the matching-name still image
                // and paired .mov simultaneously so iOS reconstitutes them into a Live Photo!
                if let pair = PhotosBrowserModel.livePhotoPairedURLs(for: url) {
                    for pairedURL in pair where !expanded.contains(pairedURL) {
                        expanded.append(pairedURL)
                    }
                } else {
                    expanded.append(url)
                }
            } else if rawURL.scheme != nil {
                expanded.append(rawURL)
            }
        }
        sendItems(expanded)
    }

    static func sendItems(_ items: [Any]) {
        guard !items.isEmpty else { return }
        DispatchQueue.main.async {
            if let service = NSSharingService(named: .sendViaAirDrop) {
                service.perform(withItems: items)
            }
        }
    }

    /// Extracts file URLs, raw dragged images (PNG/TIFF), web links, or text from a pasteboard
    /// and immediately launches native macOS AirDrop with them.
    @discardableResult
    func sendFromPasteboard(_ pasteboard: NSPasteboard) -> NSImage? {
        if let fileURLs = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !fileURLs.isEmpty {
            Self.sendNow(urls: fileURLs)
            return NSWorkspace.shared.icon(forFile: fileURLs[0].path)
        }

        var rawImageData: Data?
        if let png = pasteboard.data(forType: .png) {
            rawImageData = png
        } else if let tiff = pasteboard.data(forType: .tiff),
                  let rep = NSBitmapImageRep(data: tiff) {
            rawImageData = rep.representation(using: .png, properties: [:])
        }

        if let data = rawImageData {
            let stamp = Int(Date().timeIntervalSince1970) % 100000
            let url = tempDir.appendingPathComponent("AirDrop-\(stamp)-\(Int.random(in: 10...99)).png")
            if (try? data.write(to: url)) != nil {
                Self.sendNow(urls: [url])
                return NSImage(data: data) ?? NSWorkspace.shared.icon(forFile: url.path)
            }
        }

        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           let first = urls.first, !first.isFileURL {
            Self.sendItems([first])
            return NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        }

        if let text = pasteboard.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            if let parsedURL = URL(string: text),
               let scheme = parsedURL.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                Self.sendItems([parsedURL])
                return NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
            }
            Self.sendItems([text])
            return NSImage(systemSymbolName: "doc.plaintext", accessibilityDescription: nil)
        }

        return nil
    }

    func addFileURLs(_ urls: [URL]) {
        for url in urls {
            let std = url.standardizedFileURL
            guard !queuedItems.contains(where: { $0.url.standardizedFileURL == std }) else { continue }
            queuedItems.append(AirDropQueuedItem(url: std, isManagedTempFile: false))
        }
    }

    func addImageData(_ data: Data) {
        let pngData: Data
        if let image = NSImage(data: data),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let encoded = rep.representation(using: .png, properties: [:]) {
            pngData = encoded
        } else {
            pngData = data
        }
        let stamp = Int(Date().timeIntervalSince1970) % 100000
        let url = tempDir.appendingPathComponent("AirDrop-\(stamp)-\(Int.random(in: 10...99)).png")
        guard (try? pngData.write(to: url)) != nil else { return }
        queuedItems.append(AirDropQueuedItem(url: url, isManagedTempFile: true))
    }

    func remove(_ item: AirDropQueuedItem) {
        queuedItems.removeAll { $0.id == item.id }
        thumbnails.removeValue(forKey: item.id)
        if item.isManagedTempFile {
            try? FileManager.default.removeItem(at: item.url)
        }
    }

    func clearQueue() {
        for item in queuedItems where item.isManagedTempFile {
            try? FileManager.default.removeItem(at: item.url)
        }
        queuedItems.removeAll()
        thumbnails.removeAll()
    }

    func sendQueuedItems() {
        let urls = queuedItems.map(\.url)
        Self.sendNow(urls: urls)
    }

    func icon(for item: AirDropQueuedItem) -> NSImage {
        if let cached = thumbnails[item.id] {
            return cached
        }
        let fallback = NSWorkspace.shared.icon(forFile: item.url.path)
        let request = QLThumbnailGenerator.Request(
            fileAt: item.url,
            size: CGSize(width: 96, height: 96),
            scale: NSScreen.main?.backingScaleFactor ?? 2.0,
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let img = rep?.nsImage else { return }
            DispatchQueue.main.async {
                self?.thumbnails[item.id] = img
            }
        }
        return fallback
    }
}
