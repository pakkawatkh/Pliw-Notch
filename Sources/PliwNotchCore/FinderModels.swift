import Foundation

public enum FinderSortOrder: String, CaseIterable, Codable, Sendable, Identifiable {
    case dateModifiedDescending
    case nameAscending
    case kindAscending

    public var id: String { rawValue }
}

public enum FinderViewMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case grid
    case list

    public var id: String { rawValue }
}

public enum QuickLocationID: String, CaseIterable, Codable, Sendable, Identifiable {
    case recents
    case desktop
    case downloads
    case documents
    case home

    public var id: String { rawValue }
}

public struct FileItem: Equatable, Hashable, Identifiable, Sendable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isHidden: Bool
    public let fileSize: Int64
    public let modifiedDate: Date
    public let fileExtension: String

    public var id: String { url.path }

    public init(
        url: URL,
        name: String? = nil,
        isDirectory: Bool,
        isHidden: Bool = false,
        fileSize: Int64 = 0,
        modifiedDate: Date = .distantPast
    ) {
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.isDirectory = isDirectory
        self.isHidden = isHidden
        self.fileSize = fileSize
        self.modifiedDate = modifiedDate
        self.fileExtension = isDirectory ? "" : url.pathExtension.lowercased()
    }
}

/// Pure filtering and sorting helpers for Express Finder.
public enum FinderFiltering {
    public static func filterAndSort(
        items: [FileItem],
        query: String,
        showHidden: Bool,
        sortOrder: FinderSortOrder
    ) -> [FileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = items.filter { item in
            if !showHidden && item.isHidden {
                return false
            }
            if !trimmed.isEmpty {
                return item.name.lowercased().contains(trimmed)
            }
            return true
        }

        return filtered.sorted { lhs, rhs in
            // Folders first for Name & Kind sorting; for Recents/DateModified keep pure date order
            switch sortOrder {
            case .dateModifiedDescending:
                if lhs.modifiedDate != rhs.modifiedDate {
                    return lhs.modifiedDate > rhs.modifiedDate
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending

            case .nameAscending:
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory && !rhs.isDirectory
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending

            case .kindAscending:
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory && !rhs.isDirectory
                }
                if lhs.fileExtension != rhs.fileExtension {
                    return lhs.fileExtension < rhs.fileExtension
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    public static func formattedByteCount(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.0f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }
}

/// Pure Back / Forward navigation history stack for Express Finder.
public struct NavigationHistory<Location: Equatable & Sendable>: Equatable, Sendable {
    public private(set) var entries: [Location]
    public private(set) var currentIndex: Int

    public init(initial: Location) {
        self.entries = [initial]
        self.currentIndex = 0
    }

    public var current: Location {
        entries[currentIndex]
    }

    public var canGoBack: Bool {
        currentIndex > 0
    }

    public var canGoForward: Bool {
        currentIndex < entries.count - 1
    }

    public mutating func navigate(to location: Location) {
        guard location != current else { return }
        if currentIndex < entries.count - 1 {
            entries.removeSubrange((currentIndex + 1)...)
        }
        entries.append(location)
        currentIndex = entries.count - 1
    }

    @discardableResult
    public mutating func goBack() -> Location? {
        guard canGoBack else { return nil }
        currentIndex -= 1
        return current
    }

    @discardableResult
    public mutating func goForward() -> Location? {
        guard canGoForward else { return nil }
        currentIndex += 1
        return current
    }
}

/// Pure breadcrumb component generator relative to the user's home directory.
public struct BreadcrumbComponent: Equatable, Identifiable, Sendable {
    public let url: URL
    public let title: String
    public var id: String { url.path }

    public init(url: URL, title: String) {
        self.url = url
        self.title = title
    }

    public static func build(for directory: URL, homeDirectory: URL) -> [BreadcrumbComponent] {
        let dirPath = directory.standardizedFileURL.path
        let homePath = homeDirectory.standardizedFileURL.path

        if dirPath == homePath {
            return [BreadcrumbComponent(url: homeDirectory, title: "~")]
        }

        if dirPath.hasPrefix(homePath + "/") {
            let relative = String(dirPath.dropFirst(homePath.count + 1))
            let parts = relative.split(separator: "/").map(String.init)
            var result = [BreadcrumbComponent(url: homeDirectory, title: "~")]
            var running = homeDirectory
            for part in parts {
                running = running.appendingPathComponent(part, isDirectory: true)
                result.append(BreadcrumbComponent(url: running, title: part))
            }
            return result
        }

        var result: [BreadcrumbComponent] = []
        let parts = directory.standardizedFileURL.pathComponents
        var running = URL(fileURLWithPath: "/")
        for (idx, part) in parts.enumerated() {
            if idx == 0 && part == "/" {
                result.append(BreadcrumbComponent(url: running, title: "/"))
            } else {
                running = running.appendingPathComponent(part, isDirectory: true)
                result.append(BreadcrumbComponent(url: running, title: part))
            }
        }
        return result
    }
}
