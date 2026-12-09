import Foundation

public enum ShelfItemKind: String, Codable, Equatable, Sendable {
    case file
    case image
    case link
    case text
}

/// An item dropped onto the MacBook notch or into the Pliw Notch Shelf.
public struct ShelfItem: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let kind: ShelfItemKind
    public let title: String
    /// Local file path for `.file` and `.image` items (stored in Application Support for dragged images).
    public let filePath: String?
    /// Raw URL string for `.link` items or text content for `.text` items.
    public let payload: String?
    public let addedAt: Date

    public init(
        id: UUID = UUID(),
        kind: ShelfItemKind,
        title: String,
        filePath: String? = nil,
        payload: String? = nil,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.filePath = filePath
        self.payload = payload
        self.addedAt = addedAt
    }

    public var fileURL: URL? {
        filePath.map { URL(fileURLWithPath: $0) }
    }

    public var webURL: URL? {
        guard kind == .link, let payload else { return nil }
        return URL(string: payload)
    }
}

/// Pure, testable collection logic for the Pliw Notch Shelf (deduplication, ordering, capacity).
public struct ShelfStoreLogic: Equatable, Sendable {
    public static let maxItems = 60
    public private(set) var items: [ShelfItem]

    public init(items: [ShelfItem] = []) {
        self.items = items
    }

    /// Inserts an item at the top of the shelf, moving duplicates to the front instead of duplicating.
    public mutating func add(_ item: ShelfItem) {
        items.removeAll { existing in
            if let path = item.filePath, let existingPath = existing.filePath {
                return path == existingPath
            }
            if let payload = item.payload, let existingPayload = existing.payload {
                return existing.kind == item.kind && existingPayload == payload
            }
            return false
        }
        items.insert(item, at: 0)
        if items.count > Self.maxItems {
            items = Array(items.prefix(Self.maxItems))
        }
    }

    public mutating func remove(id: UUID) {
        items.removeAll { $0.id == id }
    }

    public mutating func clear() {
        items.removeAll()
    }
}
