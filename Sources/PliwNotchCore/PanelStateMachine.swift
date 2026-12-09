import CoreGraphics
import Foundation

/// Active tool tab inside the modular Pliw Notch drawer.
public enum NotchToolID: String, CaseIterable, Codable, Sendable, Identifiable {
    case expressFinder
    case shelf

    public var id: String { rawValue }
}

/// Visual/positioning mode of the Pliw Notch floating panel.
public enum PanelMode: Equatable, Sendable {
    case closed
    case docked
    case detached(origin: CGPoint)

    public var isOpen: Bool {
        if case .closed = self { return false }
        return true
    }

    public var isDocked: Bool {
        if case .docked = self { return true }
        return false
    }

    public var isDetached: Bool {
        if case .detached = self { return true }
        return false
    }
}

/// Pure, testable state machine controlling Pliw Notch open/close, dock/detach,
/// pinning, and drag-lock guards so the panel never collapses mid-file-drag.
public struct PanelStateMachine: Equatable, Sendable {
    public static let detachThreshold: CGFloat = 16
    public static let snapBackThreshold: CGFloat = 28

    public private(set) var mode: PanelMode = .closed
    public var activeTool: NotchToolID = .expressFinder
    public var isPinned: Bool = false
    public var isDraggingFile: Bool = false
    public var autoHideOnOutsideClick: Bool = true

    public init(
        mode: PanelMode = .closed,
        activeTool: NotchToolID = .expressFinder,
        isPinned: Bool = false,
        isDraggingFile: Bool = false,
        autoHideOnOutsideClick: Bool = true
    ) {
        self.mode = mode
        self.activeTool = activeTool
        self.isPinned = isPinned
        self.isDraggingFile = isDraggingFile
        self.autoHideOnOutsideClick = autoHideOnOutsideClick
    }

    /// Toggles the panel when the user clicks the hardware notch.
    public mutating func toggleFromNotchClick() {
        switch mode {
        case .closed:
            mode = .docked
        case .docked, .detached:
            if !isDraggingFile {
                mode = .closed
            }
        }
    }

    /// Opens the panel in docked mode if closed; if already open, keeps current mode.
    public mutating func openIfClosed() {
        if case .closed = mode {
            mode = .docked
        }
    }

    /// Explicitly closes the panel (e.g., Close button or Esc key).
    public mutating func close() {
        isDraggingFile = false
        mode = .closed
    }

    /// Updates state when the user drags the header bar.
    /// Detaches when dragged >= `detachThreshold` away from the docked anchor.
    public mutating func handleHeaderDrag(currentOrigin: CGPoint, distanceFromDockedAnchor: CGFloat) {
        guard mode.isOpen else { return }
        if case .docked = mode {
            if distanceFromDockedAnchor >= Self.detachThreshold {
                mode = .detached(origin: currentOrigin)
            }
        } else {
            mode = .detached(origin: currentOrigin)
        }
    }

    /// Evaluates whether releasing a dragged panel close to the notch should snap it back to `.docked`.
    public mutating func finishHeaderDrag(currentOrigin: CGPoint, distanceToNotch: CGFloat) {
        guard mode.isOpen else { return }
        if distanceToNotch <= Self.snapBackThreshold {
            mode = .docked
        } else {
            mode = .detached(origin: currentOrigin)
        }
    }

    /// Explicitly snaps a detached panel back underneath the notch.
    public mutating func snapToNotch() {
        if mode.isOpen {
            mode = .docked
        }
    }

    /// Handles a click outside the panel window.
    /// Returns `true` if the panel should dismiss.
    @discardableResult
    public mutating func handleOutsideClick() -> Bool {
        guard mode.isOpen else { return false }
        if isDraggingFile { return false }
        if isPinned { return false }
        if !autoHideOnOutsideClick { return false }
        // Detached floating windows stay open so the user can drag multiple files into nearby apps.
        if case .detached = mode { return false }
        mode = .closed
        return true
    }
}
