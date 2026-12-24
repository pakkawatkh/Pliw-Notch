import CoreGraphics
import XCTest
@testable import PliwNotchCore

final class PanelStateMachineTests: XCTestCase {
    func testNotchClickTogglesClosedAndDocked() {
        var sm = PanelStateMachine()
        XCTAssertEqual(sm.mode, .closed)

        sm.toggleFromNotchClick()
        XCTAssertEqual(sm.mode, .docked)

        sm.toggleFromNotchClick()
        XCTAssertEqual(sm.mode, .closed)
    }

    func testNeverClosesDuringActiveFileDrag() {
        var sm = PanelStateMachine(mode: .docked)
        sm.isDraggingFile = true

        sm.toggleFromNotchClick()
        XCTAssertEqual(sm.mode, .docked)

        let dismissed = sm.handleOutsideClick()
        XCTAssertFalse(dismissed)
        XCTAssertEqual(sm.mode, .docked)
    }

    func testDragHeaderDetachesAndSnapsBack() {
        var sm = PanelStateMachine(mode: .docked)

        // Small jitter below threshold stays docked
        sm.handleHeaderDrag(currentOrigin: CGPoint(x: 400, y: 590), distanceFromDockedAnchor: 8)
        XCTAssertEqual(sm.mode, .docked)

        // Dragging >= 16pt detaches
        sm.handleHeaderDrag(currentOrigin: CGPoint(x: 350, y: 500), distanceFromDockedAnchor: 40)
        XCTAssertEqual(sm.mode, .detached(origin: CGPoint(x: 350, y: 500)))

        // Outside click does NOT close detached floating window
        XCTAssertFalse(sm.handleOutsideClick())
        XCTAssertTrue(sm.mode.isDetached)

        // Releasing near notch snaps back to docked
        sm.finishHeaderDrag(currentOrigin: CGPoint(x: 456, y: 595), distanceToNotch: 12)
        XCTAssertEqual(sm.mode, .docked)
    }

    func testPinnedDockedPanelIgnoresOutsideClick() {
        var sm = PanelStateMachine(mode: .docked, isPinned: true)
        XCTAssertFalse(sm.handleOutsideClick())
        XCTAssertEqual(sm.mode, .docked)

        sm.isPinned = false
        XCTAssertTrue(sm.handleOutsideClick())
        XCTAssertEqual(sm.mode, .closed)
    }

    func testAutoHideDisabledAndExplicitCloseResetsDragLock() {
        var sm = PanelStateMachine(mode: .docked, isDraggingFile: true, autoHideOnOutsideClick: false)
        XCTAssertFalse(sm.handleOutsideClick())
        XCTAssertEqual(sm.mode, .docked)

        sm.isDraggingFile = false
        XCTAssertFalse(sm.handleOutsideClick())
        XCTAssertEqual(sm.mode, .docked)

        // Explicit close always clears any stuck drag lock
        sm.isDraggingFile = true
        sm.close()
        XCTAssertEqual(sm.mode, .closed)
        XCTAssertFalse(sm.isDraggingFile)

        // Snap to notch while closed does not unexpectedly open panel
        sm.snapToNotch()
        XCTAssertEqual(sm.mode, .closed)
    }
}
