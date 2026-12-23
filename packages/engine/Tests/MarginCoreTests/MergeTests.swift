import XCTest

@testable import MarginCore

/// The same rule as merge.test.ts on the website.
final class MergeTests: XCTestCase {
	private func note(_ id: String, _ type: String, at: Double = 1, _ change: (inout Entry) -> Void = { _ in }) -> Entry {
		var meta = Meta()
		meta.type = type
		var e = Entry(id: id, kind: "snippet", parent: "page", meta: meta, date: Date(timeIntervalSince1970: at))
		change(&e)
		return e
	}
	func testWhatCanMerge() {
		let text = note("a", "text")
		XCTAssertTrue(Merge.can(text, note("b", "image")))
		XCTAssertFalse(Merge.can(text, text))
		XCTAssertFalse(Merge.can(note("b", "image"), note("c", "link")))
		XCTAssertFalse(Merge.can(text, note("b", "ink")))
		XCTAssertFalse(Merge.can(text, note("b", "text") { $0.meta.result = "alone" }))
		XCTAssertFalse(Merge.can(text, note("b", "text") { $0.pending = true }))
		XCTAssertFalse(Merge.can(text, note("b", "text") { $0.parent_id = "other" }))
	}
	func testNotesJoinInTheOrderYouSeeThem() {
		let late = note("late", "text", at: 9) { $0.meta.stage = "thinking" }
		let early = note("early", "text", at: 2) { $0.meta.stage = "notes" }
		let marked = note("marked", "quote", at: 5) { $0.meta.anchor = .init(page: 3) }
		XCTAssertEqual(Merge.inOrder([early, late], "problem", stages: ["first", "thinking", "solution", "notes"]).map(\.id), ["late", "early"])
		XCTAssertEqual(Merge.inOrder([early, marked], "chapter").map(\.id), ["marked", "early"])
	}
	func testChangingAHighlight() {
		let plain = note("a", "quote") { $0.extra = "old" }
		XCTAssertEqual(plain.changes(kept: "new", own: "mine") as NSDictionary, ["body": "mine", "extra": "new"])
		XCTAssertEqual(plain.changes(kept: "old", own: "mine") as NSDictionary, ["body": "mine"])
		let table = note("b", "quote") { $0.extra = "a\tb\nc\td" }
		XCTAssertEqual(table.changes(kept: "| x |", own: "") as NSDictionary, ["body": "", "extra": "| x |", "meta": ["rich": true]])
		XCTAssertNil(note("c", "text").keptText)
	}
	func testEveryPlaceAMergedNoteCameFrom() throws {
		let json = #"{"id":"a","kind":"snippet","meta":{"type":"quote","source":{"title":"One"},"sources":[{"app":"Two"}]}}"#
		XCTAssertEqual(try JSONDecoder().decode(Entry.self, from: Data(json.utf8)).allSources.map { $0.title ?? $0.app }, ["One", "Two"])
	}
}
