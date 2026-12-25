import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case th
    case en

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .th: return "ไทย"
        case .en: return "English"
        }
    }
}

public enum DropCornerPosition: String, CaseIterable, Codable, Sendable, Identifiable {
    case bottomRight
    case bottomLeft

    public var id: String { rawValue }
}

/// Persistent settings for Pliw Notch backed by UserDefaults.
public final class PliwNotchConfig: ObservableObject {
    private enum Keys {
        static let language = "pliwNotch.language"
        static let showHoverGlow = "pliwNotch.showHoverGlow"
        static let enableOnExternalDisplays = "pliwNotch.enableOnExternalDisplays"
        static let autoHideOnOutsideClick = "pliwNotch.autoHideOnOutsideClick"
        static let finderViewMode = "pliwNotch.finderViewMode"
        static let finderSortOrder = "pliwNotch.finderSortOrder"
        static let showHiddenFiles = "pliwNotch.showHiddenFiles"
        static let pinnedFolderPaths = "pliwNotch.pinnedFolderPaths"
        static let convertHEICToJPEG = "pliwNotch.convertHEICToJPEG"
        static let dropCornerPosition = "pliwNotch.dropCornerPosition"
    }

    private let defaults: UserDefaults

    @Published public var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: Keys.language) }
    }

    @Published public var showHoverGlow: Bool {
        didSet { defaults.set(showHoverGlow, forKey: Keys.showHoverGlow) }
    }

    @Published public var enableOnExternalDisplays: Bool {
        didSet { defaults.set(enableOnExternalDisplays, forKey: Keys.enableOnExternalDisplays) }
    }

    @Published public var autoHideOnOutsideClick: Bool {
        didSet { defaults.set(autoHideOnOutsideClick, forKey: Keys.autoHideOnOutsideClick) }
    }

    @Published public var finderViewMode: FinderViewMode {
        didSet { defaults.set(finderViewMode.rawValue, forKey: Keys.finderViewMode) }
    }

    @Published public var finderSortOrder: FinderSortOrder {
        didSet { defaults.set(finderSortOrder.rawValue, forKey: Keys.finderSortOrder) }
    }

    @Published public var showHiddenFiles: Bool {
        didSet { defaults.set(showHiddenFiles, forKey: Keys.showHiddenFiles) }
    }

    @Published public var pinnedFolderPaths: [String] {
        didSet { defaults.set(pinnedFolderPaths, forKey: Keys.pinnedFolderPaths) }
    }

    @Published public var convertHEICToJPEG: Bool {
        didSet { defaults.set(convertHEICToJPEG, forKey: Keys.convertHEICToJPEG) }
    }

    @Published public var dropCornerPosition: DropCornerPosition {
        didSet { defaults.set(dropCornerPosition.rawValue, forKey: Keys.dropCornerPosition) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let rawLang = defaults.string(forKey: Keys.language),
           let parsed = AppLanguage(rawValue: rawLang) {
            self.language = parsed
        } else {
            let prefersThai = Locale.preferredLanguages.first?.hasPrefix("th") ?? false
            self.language = prefersThai ? .th : .en
        }

        self.showHoverGlow = defaults.object(forKey: Keys.showHoverGlow) as? Bool ?? true
        self.enableOnExternalDisplays = defaults.object(forKey: Keys.enableOnExternalDisplays) as? Bool ?? true
        self.autoHideOnOutsideClick = defaults.object(forKey: Keys.autoHideOnOutsideClick) as? Bool ?? true

        if let rawView = defaults.string(forKey: Keys.finderViewMode),
           let parsed = FinderViewMode(rawValue: rawView) {
            self.finderViewMode = parsed
        } else {
            self.finderViewMode = .grid
        }

        if let rawSort = defaults.string(forKey: Keys.finderSortOrder),
           let parsed = FinderSortOrder(rawValue: rawSort) {
            self.finderSortOrder = parsed
        } else {
            self.finderSortOrder = .dateModifiedDescending
        }

        self.showHiddenFiles = defaults.object(forKey: Keys.showHiddenFiles) as? Bool ?? false
        self.pinnedFolderPaths = defaults.stringArray(forKey: Keys.pinnedFolderPaths) ?? []
        self.convertHEICToJPEG = defaults.object(forKey: Keys.convertHEICToJPEG) as? Bool ?? false

        if let rawCorner = defaults.string(forKey: Keys.dropCornerPosition),
           let parsedCorner = DropCornerPosition(rawValue: rawCorner) {
            self.dropCornerPosition = parsedCorner
        } else {
            self.dropCornerPosition = .bottomRight
        }
    }

    public func pinFolder(path: String) {
        guard !pinnedFolderPaths.contains(path) else { return }
        pinnedFolderPaths.append(path)
    }

    public func unpinFolder(path: String) {
        pinnedFolderPaths.removeAll { $0 == path }
    }
}
