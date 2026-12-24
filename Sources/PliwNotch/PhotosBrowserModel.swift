import AppKit
import Foundation
import ImageIO
import Photos
import PliwNotchCore
import UniformTypeIdentifiers

enum PhotoFilterCategory: Equatable, Hashable {
    case all
    case favorites
    case screenshots
    case videos
    case selfies
    case userAlbum(id: String, title: String)
}

struct UserPhotoAlbum: Identifiable, Equatable {
    let id: String
    let title: String
    let estimatedCount: Int
}

struct PhotoAssetItem: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
    var isVideo: Bool { asset.mediaType == .video }
    var isLivePhoto: Bool { asset.mediaSubtypes.contains(.photoLive) }
    var durationText: String? {
        guard isVideo, asset.duration > 0 else { return nil }
        let total = Int(asset.duration.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

/// PhotoKit-backed model allowing Pliw Notch to browse Apple Photos,
/// drag photos/videos out into any macOS app, and drop files/images directly into Apple Photos.
final class PhotosBrowserModel: NSObject, ObservableObject, PHPhotoLibraryChangeObserver, NSFilePromiseProviderDelegate {
    private final class PhotoPromiseContext {
        let asset: PHAsset
        let filename: String
        init(asset: PHAsset, filename: String) {
            self.asset = asset
            self.filename = filename
        }
    }

    @Published private(set) var authorizationStatus: PHAuthorizationStatus
    @Published private(set) var assets: [PhotoAssetItem] = []
    @Published private(set) var thumbnails: [String: NSImage] = [:]
    @Published private(set) var userAlbums: [UserPhotoAlbum] = []
    @Published var selectedCategory: PhotoFilterCategory = .all
    @Published private(set) var isLoading: Bool = false

    private let config: PliwNotchConfig
    private let imageManager = PHCachingImageManager()
    private let exportCacheDir: URL
    private let exportQueue = DispatchQueue(label: "com.local.pliw-notch.photos-export", qos: .userInitiated, attributes: .concurrent)
    private lazy var promiseOperationQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.local.pliw-notch.photos-promise"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 2
        return q
    }()
    private var exportedURLs: [String: URL] = [:]
    private var inFlightExports: [String: DispatchGroup] = [:]
    private var thumbnailOrder: [String] = []
    private let lock = NSLock()
    private var isObservingLibrary = false

    init(config: PliwNotchConfig) {
        self.config = config
        self.authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.exportCacheDir = caches.appendingPathComponent("PliwNotchPhotos", isDirectory: true)
        try? FileManager.default.createDirectory(at: exportCacheDir, withIntermediateDirectories: true)
        super.init()

        if isAuthorized {
            startObservingIfNeeded()
        }
    }

    deinit {
        if isObservingLibrary {
            PHPhotoLibrary.shared().unregisterChangeObserver(self)
        }
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    func activateAndLoad() {
        authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if isAuthorized {
            startObservingIfNeeded()
            loadRecentAssets()
        } else if authorizationStatus == .notDetermined {
            requestAuthorization()
        }
    }

    func requestAuthorization() {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .denied || current == .restricted {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                NSWorkspace.shared.open(url)
            }
            return
        }

        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.authorizationStatus = status
                if self.isAuthorized {
                    self.startObservingIfNeeded()
                    self.loadRecentAssets()
                }
            }
        }
    }

    func selectCategory(_ category: PhotoFilterCategory) {
        guard selectedCategory != category else { return }
        selectedCategory = category
        loadRecentAssets()
    }

    func loadRecentAssets() {
        guard isAuthorized else { return }
        isLoading = true
        let category = selectedCategory

        exportQueue.async { [weak self] in
            guard let self = self else { return }

            // Refresh user custom albums list
            let albumResult = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            var albums: [UserPhotoAlbum] = []
            albumResult.enumerateObjects { collection, _, _ in
                let title = collection.localizedTitle ?? "Album"
                let count = PHAsset.fetchAssets(in: collection, options: nil).count
                if count > 0 {
                    albums.append(UserPhotoAlbum(id: collection.localIdentifier, title: title, estimatedCount: count))
                }
            }
            albums.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 160

            let fetchResult: PHFetchResult<PHAsset>
            switch category {
            case .all:
                fetchResult = PHAsset.fetchAssets(with: options)
            case .favorites:
                if let col = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil).firstObject {
                    fetchResult = PHAsset.fetchAssets(in: col, options: options)
                } else {
                    fetchResult = PHAsset.fetchAssets(with: options)
                }
            case .screenshots:
                if let col = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumScreenshots, options: nil).firstObject {
                    fetchResult = PHAsset.fetchAssets(in: col, options: options)
                } else {
                    fetchResult = PHAsset.fetchAssets(with: options)
                }
            case .videos:
                if let col = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumVideos, options: nil).firstObject {
                    fetchResult = PHAsset.fetchAssets(in: col, options: options)
                } else {
                    fetchResult = PHAsset.fetchAssets(with: .video, options: options)
                }
            case .selfies:
                if let col = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumSelfPortraits, options: nil).firstObject {
                    fetchResult = PHAsset.fetchAssets(in: col, options: options)
                } else {
                    fetchResult = PHAsset.fetchAssets(with: options)
                }
            case .userAlbum(let id, _):
                if let col = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
                    fetchResult = PHAsset.fetchAssets(in: col, options: options)
                } else {
                    fetchResult = PHAsset.fetchAssets(with: options)
                }
            }

            var loaded: [PhotoAssetItem] = []
            loaded.reserveCapacity(fetchResult.count)
            fetchResult.enumerateObjects { asset, _, _ in
                loaded.append(PhotoAssetItem(asset: asset))
            }

            DispatchQueue.main.async {
                self.userAlbums = albums
                self.assets = loaded
                self.isLoading = false
            }
        }
    }

    func thumbnail(for item: PhotoAssetItem) -> NSImage? {
        if let cached = thumbnails[item.id] {
            return cached
        }
        requestThumbnail(for: item)
        return nil
    }

    /// Pre-exports the full-resolution asset to our local cache on mouseDown so drag start is instant.
    func prepareExport(for item: PhotoAssetItem) {
        exportQueue.async { [weak self] in
            _ = self?.exportAssetSync(item.asset)
        }
    }

    /// Non-blocking drag URL lookup for main-thread `mouseDragged`:
    /// returns immediately if cached, or waits at most 120ms if an in-flight export is finishing.
    func fastDragURLOrNil(for item: PhotoAssetItem) -> URL? {
        lock.lock()
        let cached = exportedURLs[item.id]
        let inFlight = inFlightExports[item.id]
        lock.unlock()

        if let cached, FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }

        let targetURL = expectedExportDestination(for: item.asset).finalURL
        if FileManager.default.fileExists(atPath: targetURL.path) {
            lock.lock()
            exportedURLs[item.id] = targetURL
            lock.unlock()
            return targetURL
        }

        if let inFlight {
            _ = inFlight.wait(timeout: .now() + 0.12)
            lock.lock()
            let finished = exportedURLs[item.id]
            lock.unlock()
            if let finished, FileManager.default.fileExists(atPath: finished.path) {
                return finished
            }
        } else {
            prepareExport(for: item)
        }
        return nil
    }

    /// Builds an asynchronous `NSFilePromiseProvider` so dragging large photos, videos,
    /// or iCloud assets begins instantaneously without blocking the main thread.
    func makeFilePromiseProvider(for item: PhotoAssetItem) -> NSFilePromiseProvider {
        let info = expectedExportDestination(for: item.asset)
        let ext = (info.filename as NSString).pathExtension.lowercased()
        let concreteType: String
        if let ut = UTType(filenameExtension: ext), ut.conforms(to: .data) {
            concreteType = ut.identifier
        } else {
            concreteType = item.isVideo ? UTType.quickTimeMovie.identifier : UTType.jpeg.identifier
        }

        let provider = NSFilePromiseProvider(fileType: concreteType, delegate: self)
        provider.userInfo = PhotoPromiseContext(asset: item.asset, filename: info.filename)
        return provider
    }

    /// Returns a local file URL for native macOS drag-and-drop or background operations.
    func fileURLForDrag(item: PhotoAssetItem) -> URL? {
        if Thread.isMainThread {
            return fastDragURLOrNil(for: item)
        }
        lock.lock()
        let cached = exportedURLs[item.id]
        lock.unlock()
        if let cached, FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }
        return exportAssetSync(item.asset)
    }

    /// Returns local file URLs for AirDrop: for Live Photos, returns BOTH the still image (.heic/.jpg)
    /// and paired motion video (.mov) with identical base filenames simultaneously so iPhone
    /// reconstitutes them into a true Live Photo.
    func fileURLsForAirDrop(item: PhotoAssetItem) -> [URL] {
        guard let primaryURL = exportAssetSync(item.asset) else { return [] }
        if item.isLivePhoto {
            _ = exportLivePhotoBundleSync(item.asset, alongside: primaryURL)
            if let pair = Self.livePhotoPairedURLs(for: primaryURL) {
                return pair
            }
        }
        return [primaryURL]
    }

    /// Returns `[photoURL, videoURL]` with identical base filenames from the cached Live Photo bundle
    /// sitting beside an exported photo URL in our cache dir.
    static func livePhotoPairedURLs(for rawURL: URL) -> [URL]? {
        let photoURL = ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
        guard photoURL.path.contains("/PliwNotchPhotos/") else { return nil }
        let baseName = photoURL.deletingPathExtension().lastPathComponent
        let pvtDir = photoURL.deletingLastPathComponent().appendingPathComponent("\(baseName)_live.pvt", isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: pvtDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let imageExts: Set<String> = ["heic", "jpg", "jpeg", "png"]
        let videoExts: Set<String> = ["mov", "mp4"]
        guard let img = contents.first(where: { imageExts.contains($0.pathExtension.lowercased()) }),
              let mov = contents.first(where: { videoExts.contains($0.pathExtension.lowercased()) }) else {
            return nil
        }
        return [img, mov]
    }

    func openItem(_ item: PhotoAssetItem) {
        exportQueue.async { [weak self] in
            guard let url = self?.exportAssetSync(item.asset) else { return }
            DispatchQueue.main.async {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func copyItem(_ item: PhotoAssetItem) {
        exportQueue.async { [weak self] in
            guard let url = self?.exportAssetSync(item.asset) else { return }
            DispatchQueue.main.async {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects([url as NSURL])
            }
        }
    }

    func openPhotosApp() {
        let photosAppURL = URL(fileURLWithPath: "/System/Applications/Photos.app")
        NSWorkspace.shared.openApplication(at: photosAppURL, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: - Import Dropped Files / Images into Apple Photos

    func importFileURLs(_ urls: [URL]) {
        // Resolve macOS file-reference URLs (file:///.file/id=...) to real paths first
        let resolved = urls.map { ($0 as NSURL).filePathURL ?? $0 }
        // Never re-import photos that came from our own Photos export cache
        let externalURLs = resolved.filter { !$0.standardizedFileURL.path.contains("/PliwNotchPhotos/") }
        guard isAuthorized, !externalURLs.isEmpty else { return }
        PHPhotoLibrary.shared().performChanges({
            for url in externalURLs {
                let ext = url.pathExtension.lowercased()
                let utType = UTType(filenameExtension: ext)
                if utType?.conforms(to: .movie) == true || utType?.conforms(to: .video) == true {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                } else if utType?.conforms(to: .image) == true {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
            }
        }) { [weak self] success, _ in
            if success {
                DispatchQueue.main.async {
                    self?.loadRecentAssets()
                }
            }
        }
    }

    func importImageData(_ data: Data) {
        guard isAuthorized else { return }
        let tempURL = exportCacheDir.appendingPathComponent("Import-\(UUID().uuidString).png")
        let pngData: Data
        if let img = NSImage(data: data),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let encoded = rep.representation(using: .png, properties: [:]) {
            pngData = encoded
        } else {
            pngData = data
        }
        guard (try? pngData.write(to: tempURL)) != nil else { return }
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: tempURL)
        }) { [weak self] success, _ in
            try? FileManager.default.removeItem(at: tempURL)
            if success {
                DispatchQueue.main.async {
                    self?.loadRecentAssets()
                }
            }
        }
    }

    // MARK: - PHPhotoLibraryChangeObserver

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { [weak self] in
            self?.loadRecentAssets()
        }
    }

    // MARK: - Private Helpers

    private func startObservingIfNeeded() {
        guard !isObservingLibrary else { return }
        isObservingLibrary = true
        PHPhotoLibrary.shared().register(self)
    }

    private func requestThumbnail(for item: PhotoAssetItem) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true

        imageManager.requestImage(
            for: item.asset,
            targetSize: CGSize(width: 240, height: 240),
            contentMode: .aspectFill,
            options: options
        ) { [weak self] image, _ in
            guard let image = image else { return }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.storeThumbnail(image, for: item.id)
            }
        }
    }

    private func storeThumbnail(_ image: NSImage, for id: String) {
        if thumbnails[id] == nil {
            thumbnailOrder.append(id)
        }
        thumbnails[id] = image
        if thumbnailOrder.count > 260 {
            let evictCount = min(44, thumbnailOrder.count - 220)
            let evicted = thumbnailOrder.prefix(evictCount)
            for key in evicted {
                thumbnails.removeValue(forKey: key)
            }
            thumbnailOrder.removeFirst(evictCount)
        }
    }

    private func expectedExportDestination(for asset: PHAsset) -> (
        resource: PHAssetResource?,
        rawDestURL: URL,
        jpgDestURL: URL,
        finalURL: URL,
        filename: String,
        shouldConvertToJPG: Bool
    ) {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferredType: PHAssetResourceType = (asset.mediaType == .video) ? .video : .photo
        let resource = resources.first(where: { $0.type == preferredType }) ?? resources.first

        let safeID = asset.localIdentifier.replacingOccurrences(of: "/", with: "_")
        let fallbackDefault = (asset.mediaType == .video) ? "video.mov" : "photo.jpg"
        let rawOriginal = (resource?.originalFilename.isEmpty == false) ? resource!.originalFilename : fallbackDefault
        let rawExt = (rawOriginal as NSString).pathExtension.lowercased()
        let shouldConvertToJPG = config.convertHEICToJPEG && (rawExt == "heic" || rawExt == "heif")

        let rawDestURL = exportCacheDir.appendingPathComponent("\(safeID)_\(rawOriginal)")
        let jpgDestURL = rawDestURL.deletingPathExtension().appendingPathExtension("jpg")
        let finalURL = shouldConvertToJPG ? jpgDestURL : rawDestURL
        let finalFilename = shouldConvertToJPG
            ? ((rawOriginal as NSString).deletingPathExtension + ".jpg")
            : rawOriginal
        return (resource, rawDestURL, jpgDestURL, finalURL, finalFilename, shouldConvertToJPG)
    }

    private func exportAssetSync(_ asset: PHAsset) -> URL? {
        let info = expectedExportDestination(for: asset)
        guard let resource = info.resource else { return nil }

        let assetID = asset.localIdentifier
        let fm = FileManager.default

        if fm.fileExists(atPath: info.finalURL.path) {
            lock.lock()
            exportedURLs[assetID] = info.finalURL
            lock.unlock()
            return info.finalURL
        }

        // Single-flight deduplication so concurrent mouseDown + drag/promise calls never double-write
        lock.lock()
        if let existingGroup = inFlightExports[assetID] {
            lock.unlock()
            let waitBudget: TimeInterval = Thread.isMainThread ? 0.14 : 8.0
            _ = existingGroup.wait(timeout: .now() + waitBudget)
            lock.lock()
            let finished = exportedURLs[assetID]
            lock.unlock()
            if let finished, fm.fileExists(atPath: finished.path) {
                return finished
            }
            return fm.fileExists(atPath: info.finalURL.path) ? info.finalURL : nil
        }

        let group = DispatchGroup()
        group.enter()
        inFlightExports[assetID] = group
        lock.unlock()

        defer {
            lock.lock()
            inFlightExports.removeValue(forKey: assetID)
            lock.unlock()
            group.leave()
        }

        if !fm.fileExists(atPath: info.rawDestURL.path) {
            let tempRawURL = exportCacheDir.appendingPathComponent(".\(UUID().uuidString)_\(info.rawDestURL.lastPathComponent).tmp")
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true

            let semaphore = DispatchSemaphore(value: 0)
            var succeeded = false
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempRawURL, options: options) { error in
                succeeded = (error == nil)
                semaphore.signal()
            }

            let timeout: TimeInterval = Thread.isMainThread ? 0.25 : 8.0
            let result = semaphore.wait(timeout: .now() + timeout)
            guard result == .success && succeeded && fm.fileExists(atPath: tempRawURL.path) else {
                try? fm.removeItem(at: tempRawURL)
                return nil
            }

            if !fm.fileExists(atPath: info.rawDestURL.path) {
                do {
                    try fm.moveItem(at: tempRawURL, to: info.rawDestURL)
                } catch {
                    try? fm.removeItem(at: tempRawURL)
                    guard fm.fileExists(atPath: info.rawDestURL.path) else { return nil }
                }
            } else {
                try? fm.removeItem(at: tempRawURL)
            }
        }

        if info.shouldConvertToJPG {
            if !fm.fileExists(atPath: info.jpgDestURL.path) {
                let tempJpgURL = exportCacheDir.appendingPathComponent(".\(UUID().uuidString).jpg.tmp")
                if convertToJPEG(sourceURL: info.rawDestURL, destinationURL: tempJpgURL) != nil {
                    if !fm.fileExists(atPath: info.jpgDestURL.path) {
                        try? fm.moveItem(at: tempJpgURL, to: info.jpgDestURL)
                    } else {
                        try? fm.removeItem(at: tempJpgURL)
                    }
                } else {
                    try? fm.removeItem(at: tempJpgURL)
                }
            }
            if fm.fileExists(atPath: info.jpgDestURL.path) {
                lock.lock()
                exportedURLs[assetID] = info.jpgDestURL
                lock.unlock()
                return info.jpgDestURL
            }
        }

        guard fm.fileExists(atPath: info.rawDestURL.path) else { return nil }
        lock.lock()
        exportedURLs[assetID] = info.rawDestURL
        lock.unlock()
        return info.rawDestURL
    }

    // MARK: - NSFilePromiseProviderDelegate

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        promiseOperationQueue
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        if let ctx = filePromiseProvider.userInfo as? PhotoPromiseContext {
            return ctx.filename
        }
        return "Photo.jpg"
    }

    func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let ctx = filePromiseProvider.userInfo as? PhotoPromiseContext,
              let exported = exportAssetSync(ctx.asset) else {
            completionHandler(NSError(domain: "PliwNotchPhotos", code: -1))
            return
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.copyItem(at: exported, to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    /// Transcodes HEIC/HEIF images to high-quality JPEG via macOS ImageIO (preserving EXIF orientation),
    /// matching Apple Photos' native drag-out behavior so apps like LINE display them as inline photos.
    private func convertToJPEG(sourceURL: URL, destinationURL: URL) -> URL? {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let destination = CGImageDestinationCreateWithURL(
                destinationURL as CFURL,
                UTType.jpeg.identifier as CFString,
                1,
                nil
              ) else {
            return nil
        }

        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.92
        ]
        CGImageDestinationAddImageFromSource(destination, source, 0, props as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: destinationURL)
            return nil
        }
        return destinationURL
    }

    /// Builds a valid Apple `.pvt` Live Photo package (`com.apple.live-photo-bundle`)
    /// containing the original still image, paired `.mov` video, and `metadata.plist`.
    private func exportLivePhotoBundleSync(_ asset: PHAsset, alongside photoURL: URL) -> URL? {
        let baseName = photoURL.deletingPathExtension().lastPathComponent
        let pvtURL = photoURL.deletingLastPathComponent().appendingPathComponent("\(baseName)_live.pvt", isDirectory: true)
        let metadataURL = pvtURL.appendingPathComponent("metadata.plist")

        if FileManager.default.fileExists(atPath: metadataURL.path) {
            return pvtURL
        }

        let resources = PHAssetResource.assetResources(for: asset)
        guard let photoResource = resources.first(where: { $0.type == .photo }),
              let videoResource = resources.first(where: { $0.type == .pairedVideo }) else {
            return nil
        }

        let fm = FileManager.default
        try? fm.removeItem(at: pvtURL)
        guard (try? fm.createDirectory(at: pvtURL, withIntermediateDirectories: true)) != nil else {
            return nil
        }

        let photoName = photoResource.originalFilename.isEmpty ? "IMG_LIVE.HEIC" : photoResource.originalFilename
        let videoName = videoResource.originalFilename.isEmpty ? "IMG_LIVE.MOV" : videoResource.originalFilename
        let bundlePhotoURL = pvtURL.appendingPathComponent(photoName)
        let bundleVideoURL = pvtURL.appendingPathComponent(videoName)

        // Copy already-exported still photo into the .pvt bundle
        if (try? fm.copyItem(at: photoURL, to: bundlePhotoURL)) == nil {
            let opt = PHAssetResourceRequestOptions()
            opt.isNetworkAccessAllowed = true
            let sem = DispatchSemaphore(value: 0)
            PHAssetResourceManager.default().writeData(for: photoResource, toFile: bundlePhotoURL, options: opt) { _ in
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 2.5)
        }

        // Write paired motion video into the .pvt bundle
        let videoOpt = PHAssetResourceRequestOptions()
        videoOpt.isNetworkAccessAllowed = true
        let videoSem = DispatchSemaphore(value: 0)
        var videoOK = false
        PHAssetResourceManager.default().writeData(for: videoResource, toFile: bundleVideoURL, options: videoOpt) { error in
            videoOK = (error == nil)
            videoSem.signal()
        }
        _ = videoSem.wait(timeout: .now() + 3.5)

        guard videoOK,
              fm.fileExists(atPath: bundlePhotoURL.path),
              fm.fileExists(atPath: bundleVideoURL.path) else {
            try? fm.removeItem(at: pvtURL)
            return nil
        }

        let metadata: [String: Any] = ["PFVideoComplementMetadataVersionKey": "1"]
        if let plistData = try? PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0) {
            try? plistData.write(to: metadataURL)
        }

        return pvtURL
    }
}
