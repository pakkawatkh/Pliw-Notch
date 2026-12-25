import CoreGraphics
import XCTest
@testable import PliwNotchCore

final class NotchGeometryTests: XCTestCase {
    func testHardwareNotchComputation() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let left = CGRect(x: 0, y: 944, width: 656, height: 38)
        let right = CGRect(x: 856, y: 944, width: 656, height: 38)

        let geom = NotchGeometry(
            screenFrame: screen,
            auxiliaryTopLeftArea: left,
            auxiliaryTopRightArea: right
        )

        XCTAssertTrue(geom.hasHardwareNotch)
        XCTAssertEqual(geom.notchRect, CGRect(x: 656, y: 944, width: 200, height: 38))
        XCTAssertEqual(geom.triggerWindowFrame.minY, 944 - NotchGeometry.hoverLipHeight)
        XCTAssertEqual(geom.triggerWindowFrame.height, 38 + NotchGeometry.hoverLipHeight)
    }

    func testFallbackGeometryWhenNoNotch() {
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let geom = NotchGeometry(
            screenFrame: screen,
            auxiliaryTopLeftArea: nil,
            auxiliaryTopRightArea: nil,
            menuBarHeight: 28
        )

        XCTAssertFalse(geom.hasHardwareNotch)
        XCTAssertEqual(geom.notchRect.midX, 960)
        XCTAssertEqual(geom.notchRect.maxY, 1080)
        XCTAssertEqual(geom.notchRect.width, NotchGeometry.fallbackTriggerWidth)
    }

    func testDockedPanelFrameCenteredUnderNotch() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let left = CGRect(x: 0, y: 944, width: 656, height: 38)
        let right = CGRect(x: 856, y: 944, width: 656, height: 38)
        let geom = NotchGeometry(screenFrame: screen, auxiliaryTopLeftArea: left, auxiliaryTopRightArea: right)

        let panel = geom.dockedPanelFrame(size: CGSize(width: 600, height: 380))
        XCTAssertEqual(panel.midX, 756)
        // Must sit cleanly BELOW the notch & menu bar (944 - 8 = 936), never overlapping menu bar
        XCTAssertEqual(panel.maxY, 944 - NotchGeometry.dockedTopGap)
        XCTAssertEqual(panel.width, 600)
        XCTAssertEqual(panel.height, 380)
    }

    func testBottomCornerPanelFramesClearDock() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 0, y: 65, width: 1512, height: 884)
        let geom = NotchGeometry(
            screenFrame: screen,
            visibleFrame: visible,
            auxiliaryTopLeftArea: nil,
            auxiliaryTopRightArea: nil
        )

        let leftPanel = geom.cornerPanelFrame(size: CGSize(width: 640, height: 420), corner: .bottomLeft)
        XCTAssertEqual(leftPanel.minX, 14)
        XCTAssertEqual(leftPanel.minY, 75) // 10pt cleanly above 65pt Dock

        let rightPanel = geom.cornerPanelFrame(size: CGSize(width: 640, height: 420), corner: .bottomRight)
        XCTAssertEqual(rightPanel.maxX, 1512 - 14)
        XCTAssertEqual(rightPanel.minY, 75)
    }
}
