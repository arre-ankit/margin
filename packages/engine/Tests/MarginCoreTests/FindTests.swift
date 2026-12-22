import XCTest

@testable import MarginCore

final class FindTests: XCTestCase {
	func testTheAddressSaysWhatALinkIs() {
		for (link, type) in [
			"https://youtu.be/aircAruvnKk": "video", "https://vimeo.com/1": "video", "https://a.com/loop.gif?x=1": "clip",
			"https://a.com/b/shot.PNG": "picture", "https://github.com/a/b/blob/main/SKILL.md": "skill", "https://skills.sh/a": "skill",
			"https://linear.app": "link", "https://notvimeo.com/1": "link",
		] { XCTAssertEqual(Paste.find(link), type, link) }
	}

	func testASkillKnowsItsName() {
		let skill = "---\nname: critique-my-ui\ndescription: Looks\n---\n# Critique\n\nLook first."
		XCTAssertEqual(Paste.name(ofSkill: skill), "critique-my-ui")
		XCTAssertEqual(Paste.words(ofSkill: skill), "# Critique\n\nLook first.")
		XCTAssertEqual(Paste.name(ofSkill: "# Be brief\nAlways."), "Be brief")
	}

	func testAFindAndItsFileWaitUntilBothHaveArrived() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let config = URLSessionConfiguration.ephemeral
		config.protocolClasses = [FakeMargin.self]
		let api = API(base: URL(string: "http://localhost:1")!, passcode: { nil }, session: URLSession(configuration: config))
		let file = folder.appendingPathComponent("clip.mp4")
		try Data([1, 2, 3]).write(to: file)

		let outbox = try Outbox(folder: folder.appendingPathComponent("out"))
		let find = Capture.find("clip", why: " Springy ", media: "video/mp4", size: [4, 3])
		try await outbox.add(find, file: file)
		// It has its own copy, so the first one can go.
		try FileManager.default.removeItem(at: file)
		FakeMargin.seen = []
		FakeMargin.bodies = []
		FakeMargin.answer = { $0.httpMethod == "PUT" ? nil : (200, "{}") }
		let half = await outbox.flush(api)
		XCTAssertEqual(half?.waiting, 1)
		FakeMargin.answer = { _ in (200, "{}") }
		let again = try Outbox(folder: folder.appendingPathComponent("out"))
		let done = await again.flush(api)
		XCTAssertEqual(done?.sent.count, 1)
		XCTAssertEqual(FakeMargin.seen.last, "PUT /api/entries/\(find.id)/files/media")
		XCTAssertTrue(FakeMargin.bodies.contains { $0.contains(#""kind":"find""#) && $0.contains("Springy") })
	}
}
