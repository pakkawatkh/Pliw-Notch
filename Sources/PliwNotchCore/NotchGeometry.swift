import CoreGraphics
import Foundation

/// Pure coordinate geometry for computing the MacBook hardware notch rectangle,
/// non-notched fallback trigger zone, and docked floating panel frame.
/// All coordinates follow AppKit screen space (origin at bottom-left of primary screen).
public struct NotchGeometry: Equatable, Sendable {
    public static let fallbackTriggerWidth: CGFloat = 184
    public static let fallbackTriggerHeight: CGFloat = 28
    public static let hoverLipHeight: CGFloat = 0
    public static let dockedTopGap: CGFloat = 8

    public let screenFrame: CGRect
    public let notchRect: CGRect
    public let hasHardwareNotch: Bool

    public init(
        screenFrame: CGRect,
        auxiliaryTopLeftArea: CGRect?,
        auxiliaryTopRightArea: CGRect?,
        menuBarHeight: CGFloat = 28
    ) {
        self.screenFrame = screenFrame

        if let left = auxiliaryTopLeftArea,
           let right = auxiliaryTopRightArea,
           left.width > 0,
           right.width > 0,
           right.minX > left.maxX {
            let notchWidth = right.minX - left.maxX
            let notchHeight = max(left.height, right.height, 24)
            let notchX = left.maxX
            let notchY = screenFrame.maxY - notchHeight
            self.notchRect = CGRect(x: notchX, y: notchY, width: notchWidth, height: notchHeight)
            self.hasHardwareNotch = true
        } else {
            let width = min(Self.fallbackTriggerWidth, screenFrame.width * 0.25)
            let height = max(menuBarHeight, Self.fallbackTriggerHeight)
            let x = screenFrame.midX - (width / 2)
            let y = screenFrame.maxY - height
            self.notchRect = CGRect(x: x, y: y, width: width, height: height)
            self.hasHardwareNotch = false
        }
    }

    /// Trigger hit window frame: covers the notch plus a tiny bottom lip for hover feedback.
    public var triggerWindowFrame: CGRect {
        CGRect(
            x: notchRect.minX,
            y: notchRect.minY - Self.hoverLipHeight,
            width: notchRect.width,
            height: notchRect.height + Self.hoverLipHeight
        )
    }

    /// Computes the docked panel frame centered horizontally cleanly BELOW the notch / menu bar
    /// (with a breathing gap so it never overlaps the macOS Menu Bar), clamped inside the screen.
    public func dockedPanelFrame(size: CGSize) -> CGRect {
        let clampedWidth = min(size.width, max(320, screenFrame.width - 32))
        let availableHeight = max(240, (notchRect.minY - Self.dockedTopGap) - screenFrame.minY - 24)
        let clampedHeight = min(size.height, availableHeight)

        let desiredX = notchRect.midX - (clampedWidth / 2)
        let minX = screenFrame.minX + 16
        let maxX = screenFrame.maxX - clampedWidth - 16
        let x = min(max(desiredX, minX), max(minX, maxX))

        let topEdge = notchRect.minY - Self.dockedTopGap
        let y = topEdge - clampedHeight
        return CGRect(x: x, y: y, width: clampedWidth, height: clampedHeight)
    }

    /// Distance from a panel's top-center anchor to the docked position right below the notch.
    public func distanceToNotch(forPanelFrame frame: CGRect) -> CGFloat {
        let panelTopCenter = CGPoint(x: frame.midX, y: frame.maxY)
        let dockedAnchor = CGPoint(x: notchRect.midX, y: notchRect.minY - Self.dockedTopGap)
        return hypot(panelTopCenter.x - dockedAnchor.x, panelTopCenter.y - dockedAnchor.y)
    }
}
