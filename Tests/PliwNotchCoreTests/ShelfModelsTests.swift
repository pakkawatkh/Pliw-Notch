import Foundation
import XCTest
@testable import PliwNotchCore

final class ShelfModelsTests: XCTestCase {
    func testAddDeduplicatesAndMovesToTop() {
        var store = ShelfStoreLogic()
        let first = ShelfItem(kind: .file, title: "a.png", filePath: "/tmp/a.png")
        let second = ShelfItem(kind: .file, title: "b.pdf", filePath: "/tmp/b.pdf")
        let duplicateFirst = ShelfItem(kind: .file, title: "a.png", filePath: "/tmp/a.png")

        store.add(first)
        store.add(second)
        XCTAssertEqual(store.items.map(\.title), ["b.pdf", "a.png"])

        store.add(duplicateFirst)
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.map(\.title), ["a.png", "b.pdf"])
    }

    func testRemoveAndClear() {
        var store = ShelfStoreLogic()
        let link = ShelfItem(kind: .link, title: "Apple", payload: "https://apple.com")
        let text = ShelfItem(kind: .text, title: "Hello", payload: "Hello world")

        store.add(link)
        store.add(text)
        XCTAssertEqual(store.items.count, 2)

        store.remove(id: link.id)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.kind, .text)

        store.clear()
        XCTAssertTrue(store.items.isEmpty)
    }
}
