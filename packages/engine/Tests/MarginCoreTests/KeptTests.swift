import XCTest

@testable import MarginCore

/// The same cases as edge.test.ts on the website.
final class KeptTests: XCTestCase {
	private func chapter(_ id: String, _ position: Int, _ start: Int? = nil) -> Entry {
		var meta = Meta()
		meta.startPage = start
		return Entry(id: id, kind: "chapter", parent: "book", meta: meta, position: position)
	}
	private func note(_ id: String, _ parent: String, _ page: Int? = nil, at: Double = 1) -> Entry {
		var meta = Meta()
		meta.anchor = page.map { .init(page: $0) }
		return Entry(id: id, kind: "snippet", parent: parent, meta: meta, date: Date(timeIntervalSince1970: at))
	}
	func testLongerChaptersAreThicker() {
		let edge = PageEdge(chapters: [chapter("b", 2, 41), chapter("a", 1, 1)])
		XCTAssertEqual(edge.spans.map(\.chapter.id), ["a", "b"])
		XCTAssertEqual(edge.spans.map(\.share), [40.0 / 61, 21.0 / 61])
	}
	func testEqualChaptersWhenPagesArentKnown() {
		XCTAssertEqual(PageEdge(chapters: [chapter("a", 1), chapter("b", 2, 9)]).spans[0].share, 0.5)
		XCTAssertTrue(PageEdge(chapters: []).rows(300).isEmpty)
	}
	func testEveryChapterHasRoomForItsName() {
		let edge = PageEdge(chapters: (1...12).map { chapter("\($0)", $0) })
		XCTAssertEqual(edge.rows(1008).map(\.count), [12])
		XCTAssertEqual(edge.rows(960).map(\.count), [6, 6])
		XCTAssertEqual(edge.rows(340).map(\.count), [4, 4, 4])
		let widths = PageEdge.widths(edge.rows(340)[0], 340)
		XCTAssertEqual(widths.reduce(9, +), 340, accuracy: 0.001)
		XCTAssertTrue(widths.allSatisfy { $0 >= PageEdge.room })
	}
	func testHistoryIsOldestFirst() {
		let book = Entry(id: "book", kind: "book")
		let kept = Kept([note("2", "a", at: 20), note("1", "book", at: 10), chapter("a", 1), book])
		XCTAssertEqual(kept.things.map(\.id), ["book"])
		XCTAssertEqual(kept.notes.map(\.id), ["1", "2"])
	}
	func testTopics() throws {
		let json = #"{"id":"p","kind":"note","topic":"Craft","meta":{"topics":["Making"],"startPage":4}}"#
		let e = try JSONDecoder().decode(Entry.self, from: Data(json.utf8))
		XCTAssertEqual(e.topics, ["Craft", "Making"])
		XCTAssertTrue(e.isAbout("Making") && e.isAbout(nil) && !e.isAbout("Life"))
	}
}
