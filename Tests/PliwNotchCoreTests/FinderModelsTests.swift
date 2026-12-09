import CoreGraphics
import Foundation
import XCTest
@testable import PliwNotchCore

final class FinderModelsTests: XCTestCase {
    func testFilterAndSortHiddenAndQuery() {
        let now = Date()
        let items = [
            FileItem(url: URL(fileURLWithPath: "/tmp/.env"), isDirectory: false, isHidden: true, modifiedDate: now),
            FileItem(url: URL(fileURLWithPath: "/tmp/Beta.png"), isDirectory: false, modifiedDate: now.addingTimeInterval(-100)),
            FileItem(url: URL(fileURLWithPath: "/tmp/Alpha"), isDirectory: true, modifiedDate: now.addingTimeInterval(-200)),
            FileItem(url: URL(fileURLWithPath: "/tmp/notes.txt"), isDirectory: false, modifiedDate: now.addingTimeInterval(-50))
        ]

        let byName = FinderFiltering.filterAndSort(items: items, query: "", showHidden: false, sortOrder: .nameAscending)
        XCTAssertEqual(byName.map(\.name), ["Alpha", "Beta.png", "notes.txt"])

        let byDate = FinderFiltering.filterAndSort(items: items, query: "", showHidden: false, sortOrder: .dateModifiedDescending)
        XCTAssertEqual(byDate.map(\.name), ["notes.txt", "Beta.png", "Alpha"])

        let queried = FinderFiltering.filterAndSort(items: items, query: "env", showHidden: true, sortOrder: .nameAscending)
        XCTAssertEqual(queried.map(\.name), [".env"])
    }

    func testNavigationHistoryBackAndForward() {
        var history = NavigationHistory(initial: "/Desktop")
        history.navigate(to: "/Downloads")
        history.navigate(to: "/Documents")

        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)
        XCTAssertEqual(history.goBack(), "/Downloads")
        XCTAssertTrue(history.canGoForward)

        // Branching clears forward history
        history.navigate(to: "/Pictures")
        XCTAssertFalse(history.canGoForward)
        XCTAssertEqual(history.current, "/Pictures")
    }

    func testBreadcrumbsUnderHome() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let dir = URL(fileURLWithPath: "/Users/tester/Downloads/Assets", isDirectory: true)
        let crumbs = BreadcrumbComponent.build(for: dir, homeDirectory: home)
        XCTAssertEqual(crumbs.map(\.title), ["~", "Downloads", "Assets"])
    }
}
