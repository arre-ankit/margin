import XCTest

@testable import MarginCore

final class FindTests: XCTestCase {
	func testTheAddressSaysWhereALinkBelongs() {
		let known: [String: String?] = [
			"https://youtu.be/aircAruvnKk": "watch", "https://vimeo.com/1": "watch", "https://a.com/loop.gif?x=1": "inspiration",
			"https://a.com/b/shot.PNG": "inspiration", "https://github.com/a/b/blob/main/SKILL.md": "skill", "https://skills.sh/a": "skill",
			"https://github.com/anthropics/skills": "skill", "https://github.com/a/claude-skills/tree/main": "skill",
			"https://github.com/a/skillshare": nil, "https://ui.shadcn.com/docs": "component", "https://www.awwwards.com/": "inspiration",
			"https://www.npmjs.com/package/x": "tool", "https://linear.app": nil, "https://notvimeo.com/1": nil,
		]
		for (link, type) in known { XCTAssertEqual(Paste.find(link), type, link) }
		XCTAssertEqual(Paste.link("HTTPS://magicui.design/Docs")?.absoluteString, "https://magicui.design/Docs")
		XCTAssertNil(Paste.link("https://a.com and more"))
		XCTAssertTrue(Paste.plays("https://www.loom.com/share/1"))
		XCTAssertFalse(Paste.plays("https://dev.to/a"))
	}

	func testASkillsLinkAndItsInstallCommandAreTheSameThing() {
		let command = "npx skills add https://github.com/anthropics/skills --skill frontend-design"
		let page = "https://skills.sh/anthropics/skills/frontend-design"
		XCTAssertEqual(Paste.install(page), command)
		XCTAssertEqual(Paste.install("https://github.com/anthropics/skills/blob/main/skills/frontend-design/SKILL.md"), command)
		XCTAssertEqual(Paste.install("https://github.com/a/b"), "npx skills add https://github.com/a/b")
		XCTAssertNil(Paste.install("https://a.com/x/y"))
		XCTAssertEqual(Paste.page(ofCommand: "$ " + command)?.absoluteString, page)
		XCTAssertEqual(Paste.page(ofCommand: "npx skills add a/b@c -g -y")?.absoluteString, "https://skills.sh/a/b/c")
		XCTAssertEqual(Paste.page(ofCommand: "npx skills add a/b")?.absoluteString, "https://github.com/a/b")
		XCTAssertNil(Paste.page(ofCommand: "npx create-app a/b"))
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
		let find = Capture.find("inspiration", why: " Springy ", media: "video/mp4", size: [4, 3])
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
