import XCTest

@testable import MarginCore

/// Stands in for Margin: remembers what it was sent and can be told to fail.
final class FakeMargin: URLProtocol {
	nonisolated(unsafe) static var answer: (URLRequest) -> (Int, String)? = { _ in (200, "{}") }
	nonisolated(unsafe) static var seen: [String] = []
	nonisolated(unsafe) static var bodies: [String] = []
	override class func canInit(with request: URLRequest) -> Bool { true }
	override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
	override func stopLoading() {}
	override func startLoading() {
		Self.seen.append("\(request.httpMethod!) \(request.url!.path)")
		if let stream = request.httpBodyStream {
			stream.open()
			var data = Data()
			var buffer = [UInt8](repeating: 0, count: 4096)
			while case let n = stream.read(&buffer, maxLength: 4096), n > 0 { data.append(buffer, count: n) }
			Self.bodies.append(String(decoding: data, as: UTF8.self))
		}
		guard let (status, body) = Self.answer(request) else {
			client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
			return
		}
		let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
		client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		client?.urlProtocol(self, didLoad: Data(body.utf8))
		client?.urlProtocolDidFinishLoading(self)
	}
}

final class OutboxTests: XCTestCase {
	var folder: URL!
	var api: API!
	let page = Page(id: "chapter-1", title: "Reliability", book: "DDIA")

	override func setUp() {
		folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		FakeMargin.seen = []
		FakeMargin.bodies = []
		FakeMargin.answer = { _ in (200, "{}") }
		let config = URLSessionConfiguration.ephemeral
		config.protocolClasses = [FakeMargin.self]
		api = API(base: URL(string: "http://localhost:1")!, passcode: { "secret" }, session: URLSession(configuration: config))
	}
	override func tearDown() { try? FileManager.default.removeItem(at: folder) }

	func testCaptureSurvivesBeingOfflineAndARestart() async throws {
		let capture = Capture(kind: .quote, text: "Faults are not failures", page: page, source: nil)
		FakeMargin.answer = { _ in nil }
		let before = try Outbox(folder: folder)
		try await before.add(capture)
		let failed = await before.flush(api)
		XCTAssertEqual(failed?.error, .offline)
		XCTAssertEqual(failed?.waiting, 1)

		FakeMargin.answer = { _ in (200, "{}") }
		let after = try Outbox(folder: folder)
		let sent = await after.flush(api)
		XCTAssertEqual(sent?.sent.map(\.id), [capture.id])
		XCTAssertEqual(sent?.waiting, 0)
		XCTAssertTrue(FakeMargin.bodies.last!.contains("chapter-1"))
	}

	func testScreenshotIsKeptUntilThePictureItselfArrives() async throws {
		let outbox = try Outbox(folder: folder)
		try await outbox.add(Capture(kind: .image, text: "", page: page, source: nil), image: Data([1, 2, 3]))
		FakeMargin.answer = { $0.httpMethod == "PUT" ? nil : (200, "{}") }
		let half = await outbox.flush(api)
		XCTAssertEqual(half?.waiting, 1)
		FakeMargin.answer = { _ in (200, "{}") }
		let done = await outbox.flush(api)
		XCTAssertEqual(done?.sent.count, 1)
	}

	func testDeletedPageStillKeepsTheCapture() async throws {
		let outbox = try Outbox(folder: folder)
		try await outbox.add(Capture(kind: .quote, text: "x", page: page, source: nil))
		FakeMargin.answer = { _ in
			FakeMargin.bodies.last!.contains("chapter-1") ? (404, #"{"error":"gone"}"#) : (201, "{}")
		}
		let report = await outbox.flush(api)
		XCTAssertEqual(report?.missing, ["chapter-1"])
		XCTAssertEqual(report?.waiting, 0)
	}

	func testWrongAddressIsNotMistakenForADeletedPage() async throws {
		let outbox = try Outbox(folder: folder)
		try await outbox.add(Capture(kind: .quote, text: "x", page: page, source: nil))
		FakeMargin.answer = { _ in (404, "<html>") }
		let report = await outbox.flush(api)
		XCTAssertEqual(report?.waiting, 1)
	}

	func testSignsInWhenLockedThenRetries() async throws {
		FakeMargin.answer = { _ in
			FakeMargin.seen.contains("POST /api/login") ? (200, "{}") : (401, #"{"error":"locked","code":"locked"}"#)
		}
		_ = try await api.send("/entries")
		XCTAssertEqual(FakeMargin.seen, ["GET /api/entries", "POST /api/login", "GET /api/entries"])
	}

	func testAPageMadeOfflineArrivesBeforeWhatWasSavedToIt() async throws {
		let outbox = try Outbox(folder: folder)
		let made = Entry(id: "page-1", kind: "note", topic: "Evals", title: "LLM judges", date: Date(timeIntervalSinceNow: -5))
		try await outbox.add(Capture(kind: .quote, text: "inside", page: Page(id: "page-1", title: "LLM judges")))
		try await outbox.add(Capture(page: made))

		let shown = Snapshot.merge([], waiting: await outbox.waiting())
		XCTAssertEqual(shown.map(\.name), ["LLM judges", "inside"])
		XCTAssertEqual(shown.last?.topic, "Evals")
		XCTAssertTrue(shown.allSatisfy(\.pending))

		let report = await outbox.flush(api)
		XCTAssertEqual(report?.sent.count, 2)
		XCTAssertTrue(FakeMargin.bodies[0].contains(#""kind":"note""#))
		XCTAssertTrue(FakeMargin.bodies[1].contains(#""parent_id":"page-1""#))
	}

	func testCapturesQueuedByTheFirstVersionStillLoad() async throws {
		let outbox = try Outbox(folder: folder)
		let old = #"{"id":"a","kind":"quote","text":"kept","date":1,"page":{"id":"p","title":"T","book":"B"},"source":{"app":"Preview"}}"#
		try Data(old.utf8).write(to: folder.appendingPathComponent("a.json"))
		let waiting = await outbox.waiting()
		XCTAssertEqual(waiting.first?.entry.extra, "kept")
	}

	func testLibraryPagesThroughAndSkipsWhatItCannotRead() async throws {
		let row = { (n: Int) in #"{"id":"\#(n)","kind":"note","created_at":\#(n),"meta":{"anchor":"odd"}}"# }
		FakeMargin.answer = { r in
			if r.url!.path == "/api/topics" { return (200, #"[{"name":"DSA","count":0}]"#) }
			if r.url!.query == "before=101" { return (200, "[\(row(100)),{\"broken\":1}]") }
			return (200, "[" + (101...300).reversed().map(row).joined(separator: ",") + "]")
		}
		let library = try await api.library()
		XCTAssertEqual(library.entries.count, 201)
		XCTAssertEqual(library.topics, ["DSA"])
	}

	func testWhatYouAddWhileSharingIsSentAsYourOwnWords() async throws {
		let outbox = try Outbox(folder: folder)
		var capture = Capture.words("Faults are not failures", page: page)
		capture.own = "say this first"
		try await outbox.add(capture)
		_ = await outbox.flush(api)
		XCTAssertTrue(FakeMargin.bodies[0].contains(#""body":"say this first""#))
		XCTAssertTrue(FakeMargin.bodies[0].contains(#""extra":"Faults are not failures""#))
	}

	func testADailyLimitKeepsThePictureWaiting() async throws {
		let outbox = try Outbox(folder: folder)
		try await outbox.add(Capture(kind: .image, text: "", page: page), image: Data([1]))
		FakeMargin.answer = { $0.httpMethod == "PUT" ? (429, #"{"error":"That's today's limit for uploads."}"#) : (200, "{}") }
		let today = await outbox.flush(api)
		XCTAssertEqual(today?.waiting, 1)
		XCTAssertEqual(today?.error, .server("That's today's limit for uploads."))
		// A limit isn't a lock, so the passcode isn't sent again.
		XCTAssertFalse(FakeMargin.seen.contains("POST /api/login"))
		FakeMargin.answer = { _ in (200, "{}") }
		let tomorrow = await outbox.flush(api)
		XCTAssertEqual(tomorrow?.sent.count, 1)
	}

	func testPhotosAreSentAsPhotos() async throws {
		var types: [String] = []
		FakeMargin.answer = { r in
			if r.httpMethod == "PUT" { types.append(r.value(forHTTPHeaderField: "content-type") ?? "") }
			return (200, "{}")
		}
		let outbox = try Outbox(folder: folder)
		try await outbox.add(Capture(kind: .image, text: "", page: page), image: Data([0xFF, 0xD8, 0xFF]))
		try await outbox.add(Capture(kind: .image, text: "", page: page), image: Data([0x89, 0x50]))
		_ = await outbox.flush(api)
		XCTAssertEqual(types, ["image/jpeg", "image/png"])
	}

	func testPastedContentsPage() {
		XCTAssertEqual(
			Paste.chapters("1. Scale From Zero ..... 5\nChapter 2: Estimation\t33\n\n• 3D rendering\n2001: a retrospective"),
			["Scale From Zero", "Estimation", "3D rendering", "2001: a retrospective"])
	}

	func testPastedLinks() {
		XCTAssertEqual(Paste.youtube("https://www.youtube.com/watch?t=3&v=aqz-KE-bpKQ"), "aqz-KE-bpKQ")
		XCTAssertEqual(Paste.leetcode("https://leetcode.com/problems/two-sum/"), "two-sum")
		XCTAssertEqual(Paste.leetcode("Look: https://leetcode.com/contest/weekly-1/problems/Two-Sum/?a=1"), "two-sum")
		XCTAssertNil(Paste.leetcode("https://leetcode.com/problemset/"))
		XCTAssertNil(Paste.link("see https://example.com"))
	}

	func testWhereASharedVideoStarts() {
		XCTAssertEqual(Paste.start("https://youtu.be/aircAruvnKk?si=abc123&t=95"), 95)
		XCTAssertEqual(Paste.start("https://www.youtube.com/watch?v=aircAruvnKk&t=1h2m3s"), 3723)
		XCTAssertNil(Paste.start("https://youtu.be/aircAruvnKk?si=t12345678"))
	}

	func testNotesSitUnderTheirChapter() {
		func note(_ id: String, _ t: Double?) -> Entry {
			var meta = Meta()
			meta.t = t
			return Entry(id: id, kind: "snippet", meta: meta)
		}
		let marks = [VideoMark(t: 0, title: "Intro"), VideoMark(t: 60, title: "Middle"), VideoMark(t: 120, title: "End")]
		let parts = Videos.outline([note("why", nil), note("a", 59), note("b", 60), note("c", 900)], marks)
		XCTAssertEqual(parts.map { $0.notes.map(\.id) }, [["why"], ["a"], ["b"], ["c"]])
		XCTAssertEqual(Videos.outline([note("a", 5)], []).map { $0.notes.count }, [1])
	}

	func testATopicIsSuggestedForAVideo() {
		var meta = Meta()
		meta.author = "3Blue1Brown"
		let before = Entry(id: "v", kind: "video", topic: "Maths", meta: meta)
		let topics = ["DSA", "Machine learning"]
		XCTAssertEqual(Videos.topic(title: "Anything", author: "3Blue1Brown", in: [before], topics: topics), "Maths")
		XCTAssertEqual(Videos.topic(title: "Intro to machine learning", author: "X", in: [before], topics: topics), "Machine learning")
		XCTAssertNil(Videos.topic(title: "Cooking rice", author: "", in: [before], topics: topics))
	}

	func testAProblemsPage() {
		let bare = Capture.problem("lru-cache", topic: " ", details: nil).entry
		XCTAssertEqual(bare.title, "Lru Cache")
		XCTAssertEqual(bare.topic, "DSA")
		XCTAssertEqual(bare.leetcode, "lru-cache")
		// Saved by an older version, which only kept the address.
		var meta = Meta()
		meta.url = "https://leetcode.com/problems/lru-cache/description/"
		XCTAssertEqual(Entry(id: "p", kind: "problem", meta: meta).leetcode, "lru-cache")
	}

	/// The website's problems.test.ts checks the same days.
	func testAProblemComesBackLaterEachTimeYouSolveItAlone() {
		let calendar = Calendar.current
		func on(_ day: Int, _ hour: Int = 9) -> Date { calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour))! }
		func again(_ tries: (Date, String)...) -> DateComponents? {
			let notes = tries.map { date, result in
				var meta = Meta()
				meta.result = result
				return Entry(id: UUID().uuidString, kind: "snippet", meta: meta, date: date)
			}
			return Problems.again(notes, days: ["alone": [3, 7, 30], "hint": [2], "saw": [1]]).map {
				calendar.dateComponents([.month, .day, .hour], from: $0)
			}
		}
		func day(_ month: Int, _ day: Int) -> DateComponents { DateComponents(month: month, day: day, hour: 0) }
		XCTAssertNil(again())
		XCTAssertEqual(again((on(1), "saw")), day(1, 2))
		XCTAssertEqual(again((on(1), "hint")), day(1, 3))
		XCTAssertEqual(again((on(1), "alone")), day(1, 4))
		XCTAssertEqual(again((on(4), "alone"), (on(1), "alone")), day(1, 11))
		XCTAssertEqual(again((on(1), "alone"), (on(4), "alone"), (on(11), "alone")), day(2, 10))
		XCTAssertEqual(again((on(1), "alone"), (on(1, 20), "alone")), day(1, 4))
		XCTAssertEqual(again((on(1), "alone"), (on(4), "saw"), (on(5), "alone")), day(1, 8))
	}

	func testCleaning() {
		XCTAssertEqual(
			Clean.quote("a scal-\nable system\ncopes with load\n\nNext point", fromPDF: true),
			"a scalable system copes with load\n\nNext point")
		XCTAssertEqual(Clean.quote("one\ntwo\n", fromPDF: false), "one\ntwo")
		XCTAssertEqual(Clean.server("localhost:5173/e/1")?.absoluteString, "http://localhost:5173")
		XCTAssertEqual(Clean.server("margin.example.com")?.absoluteString, "https://margin.example.com")
		XCTAssertNil(Clean.server("http://margin.example.com"))
		XCTAssertNil(Clean.server("http://localhost.evil.com"))
		XCTAssertEqual(Clean.server("localhost.evil.com")?.scheme, "https")
	}
}
