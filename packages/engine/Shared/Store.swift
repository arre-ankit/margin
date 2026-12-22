import MarginCore
import SwiftUI

#if os(macOS)
	import ServiceManagement
#endif

enum Route: Hashable {
	case everything, history, kind(String), topic(String), finds(String), trash, settings
}

@MainActor
final class Store: ObservableObject {
	nonisolated static let name = Profile.name
	nonisolated static let isLocal = Profile.isLocal
	static let shared = Store()

	enum Connection: Equatable { case unknown, online, trouble(String) }

	@Published private(set) var entries: [Entry] = []
	/// Things you like. They have a side of their own and never show among `entries`.
	@Published private(set) var finds: [Entry] = []
	@Published private(set) var topics: [String] = []
	@Published private(set) var page: Page?
	@Published private(set) var recent: [Page] = []
	@Published private(set) var server: URL
	@Published private(set) var waiting = 0
	@Published private(set) var syncing = false
	@Published private(set) var synced: Date?
	@Published private(set) var connection = Connection.unknown
	#if os(macOS)
		@Published private(set) var shortcuts: [Action: Shortcut] = [:]
		@Published private(set) var taken: Set<Action> = []
		/// Save whatever is copied, in any app, while a page is capturing.
		@Published var copies = Profile.defaults.bool(forKey: "copies") {
			didSet {
				defaults.set(copies, forKey: "copies")
				Clipboard.shared.reset()
			}
		}
	#endif

	@Published private(set) var route: Route = .everything
	@Published var path: [String] = []
	@Published var focus: String?
	@Published var creating: Kind?
	@Published var searching = 0
	@Published var problem: String?

	private(set) var api: API
	let outbox: Outbox
	private var defaults: UserDefaults { Profile.defaults }
	/// Unsaved typing, kept while Margin is locked.
	var drafts: [String: String] = [:]
	private let cache: URL
	private var known: Snapshot
	private var byID: [String: Entry] = [:]
	private var inside: [String: [Entry]] = [:]
	/// The same library as your history sees it.
	private(set) var kept = Kept()
	private var again = false
	private var timer: Timer?

	private init() {
		// The same library, at the address it moved to.
		let old = "https://interview-prep.ankit992827.workers.dev"
		let moved = Profile.defaults.string(forKey: "server") == old
		if moved { Profile.defaults.set("https://notes.ankitkr.com", forKey: "server") }
		let address = Profile.server
		server = address
		api = API(base: address, passcode: { Passcode.read() })
		do { outbox = try Outbox(folder: Profile.outbox) } catch { fatalError("Can't create the outbox folder: \(error)") }
		cache = Profile.library
		known = Snapshot.load(cache, server: moved ? old : address.absoluteString)
		if moved {
			known.server = address.absoluteString
			known.save(cache)
		}
		page = Profile.load("page", Page.self)
		recent = Profile.load("recent", [Page].self) ?? []
		#if os(macOS)
			let saved = Profile.load("shortcuts", [String: Shortcut].self) ?? [:]
			for action in Action.allCases { shortcuts[action] = saved[action.rawValue] ?? action.standard }
		#endif
		topics = known.topics
		arrange(known.entries)
	}

	private func keep(_ value: some Encodable, _ key: String) {
		defaults.set(try? JSONEncoder().encode(value), forKey: key)
	}

	func start() {
		#if os(macOS)
			registerShortcuts()
		#endif
		timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
			Task { @MainActor in
				if Store.shared.waiting > 0 || Device.isActive { await Store.shared.sync() }
			}
		}
		Task {
			await show()
			await sync()
		}
	}

	// MARK: Reading

	private func arrange(_ all: [Entry]) {
		let sorted = all.sorted { $0.created_at > $1.created_at }
		let (likes, notes) = (sorted.filter(\.isFind), sorted.filter { !$0.isFind })
		guard notes != entries || likes != finds else { return }
		byID = Dictionary(sorted.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
		inside = Dictionary(grouping: sorted.filter { $0.parent_id != nil }, by: { $0.parent_id! })
		kept = Kept(sorted)
		entries = notes
		finds = likes
	}
	private func show() async {
		let queued = await outbox.waiting()
		waiting = queued.count
		arrange(Snapshot.merge(known.entries, waiting: queued))
		topics = known.topics + Set(queued.compactMap { $0.made?.topic }).subtracting(known.topics).sorted()
	}
	func entry(_ id: String?) -> Entry? { id.flatMap { byID[$0] } }
	func children(_ id: String) -> [Entry] { inside[id] ?? [] }
	func chapters(_ id: String) -> [Entry] {
		children(id).filter { $0.kind == "chapter" }.sorted { ($0.position, $0.created_at) < ($1.position, $1.created_at) }
	}
	func snippets(_ id: String) -> [Entry] { children(id).filter(\.isSnippet) }
	func noteCount(_ id: String) -> Int { snippets(id).count + chapters(id).reduce(0) { $0 + snippets($1.id).count } }
	func pages(_ kind: String) -> [Entry] { entries.filter { $0.kind == kind } }
	/// What you saved about a topic, one kind at a time. Your notes are inside each thing.
	func about(_ topic: String) -> [(kind: Kind, items: [Entry])] {
		Kind.all.map { kind in (kind, pages(kind.id).filter { $0.isAbout(topic) }) }.filter { !$0.items.isEmpty }
	}
	func origin(_ e: Entry) -> String {
		let parent = entry(e.parent_id)
		return [entry(parent?.parent_id)?.name, parent?.name].compactMap { $0 }.joined(separator: " · ")
	}
	func search(_ text: String, in list: [Entry]) -> [Entry] {
		let words = text.lowercased().split(whereSeparator: \.isWhitespace)
		guard !words.isEmpty else { return list }
		return list.filter { e in
			let all = "\(e.title) \(e.body) \(e.extra) \(e.topic ?? "") \(origin(e))".lowercased()
			return words.allSatisfy { all.contains($0) }
		}
	}

	// MARK: Going places

	func open(_ e: Entry) {
		if e.isSnippet {
			guard let parent = e.parent_id else { return }
			focus = e.id
			visit(parent)
		} else {
			focus = nil
			visit(e.id)
		}
	}
	func go(_ new: Route) {
		switch new {
		case .finds: onFinds = true
		case .trash, .settings: break
		default: onFinds = false
		}
		route = new
		path = []
	}
	private func visit(_ id: String) { if path.last != id { path.append(id) } }
	/// The website sends finds on to their own side.
	/// The page a note came from, when there's a PDF to open there.
	func pdfPage(_ note: Entry) -> Int? {
		let home = entry(note.parent_id)
		return home?.file("pdf") ?? entry(home?.parent_id)?.file("pdf") == nil ? nil : note.meta.anchor?.page
	}
	func webURL(_ id: String?) -> URL { URL(string: id.map { "/e/\($0)" } ?? "/", relativeTo: server)!.absoluteURL }

	// MARK: Capturing

	func capture(to new: Page) {
		page = new
		recent = Array(([new] + recent.filter { $0.id != new.id }).prefix(5))
		keep(new, "page")
		keep(recent, "recent")
		#if os(macOS)
			Clipboard.shared.reset()
		#endif
	}
	func capture(to e: Entry) { capture(to: Page(id: e.id, title: e.name, book: entry(e.parent_id)?.name)) }
	/// The iPhone's share sheet can change the page while the app is closed.
	func reloadPage() {
		page = Profile.load("page", Page.self)
		recent = Profile.load("recent", [Page].self) ?? []
	}
	func stopCapturing() {
		page = nil
		defaults.removeObject(forKey: "page")
	}

	// MARK: Finds

	/// Which of the two sides you're on. Trash and settings belong to both.
	@Published private(set) var onFinds = false
	/// What you're looking for among them.
	@Published var findText = ""
	/// The finds on the wall you came from, in the order you saw them.
	var wall: [String] = []
	/// The find being saved right now.
	@Published var saving: FindDraft?
	/// Shows what was just put in the outbox, then sends it.
	func refresh() async {
		await show()
		await sync()
	}

	// MARK: Making things. All of it is written to this device first, then sent.

	func save(_ capture: Capture, image: Data? = nil) async {
		do { try await outbox.add(capture, image: image) } catch {
			Toast.show("Couldn't save that", error.localizedDescription, bad: true)
			return
		}
		await show()
		await sync(announce: !Device.isActive)
	}

	@discardableResult
	func make(
		_ kind: Kind, title: String, topic: String? = nil, parent: Entry? = nil, author: String? = nil, url: String? = nil,
		cover: Int? = nil, chapters: [String] = []
	) async -> Entry {
		if kind == .video, let url, let id = Paste.youtube(url) { return await video(id, topic: topic) }
		if kind == .problem, let url, let slug = Paste.leetcode(url) { return await leetcode(slug, topic: topic) }
		var meta = Meta()
		meta.url = url
		meta.author = author
		meta.cover = cover
		let topic = topic?.trimmingCharacters(in: .whitespaces)
		let made = Entry(
			id: UUID().uuidString.lowercased(), kind: kind.id, parent: parent?.id,
			topic: parent?.topic ?? (topic?.isEmpty == false ? topic : nil),
			title: title.trimmingCharacters(in: .whitespacesAndNewlines), meta: meta,
			position: parent.map { (self.chapters($0.id).map(\.position).max() ?? 0) + 1 } ?? 0, pending: true)
		do {
			try await outbox.add(Capture(page: made))
			for (i, name) in chapters.enumerated() {
				// Each a moment later than the last, so they're sent after the book and in order.
				try await outbox.add(
					Capture(
						page: Entry(
							id: UUID().uuidString.lowercased(), kind: Kind.chapter.id, parent: made.id, topic: made.topic, title: name,
							position: i + 1, date: made.date.addingTimeInterval(Double(i + 1) / 1000), pending: true)))
			}
		} catch { problem = error.localizedDescription }
		await show()
		Task { await sync() }
		return made
	}

	/// The same video or problem twice would split its notes over two pages, so this gives back the one you have.
	private func video(_ id: String, topic: String?) async -> Entry {
		await once({ $0.meta.youtube == id }) { .video(id, topic: topic, details: await api.video(id)) }
	}
	private func leetcode(_ slug: String, topic: String?) async -> Entry {
		await once({ $0.leetcode == slug }) { .problem(slug, topic: topic, details: await api.problem(slug)) }
	}
	private func once(_ same: (Entry) -> Bool, _ make: () async -> Capture) async -> Entry {
		func known() -> Entry? { entries.first { ($0.kind == "video" || $0.kind == "problem") && same($0) } }
		if let known = known() { return known }
		let made = await make()
		if let known = known() { return known }
		do { try await outbox.add(made) } catch { problem = error.localizedDescription }
		await show()
		Task { await sync() }
		return made.entry
	}
	/// Playing a video moves it along by itself. If that can't be saved now, it isn't worth interrupting for.
	func watch(_ e: Entry, _ state: String) async {
		guard !e.pending, e.watch != state, (try? await api.edit(e.id, ["meta": ["watch": state]])) != nil else { return }
		await sync()
	}

	/// Changing something already in Margin needs a connection.
	private func change(_ job: () async throws -> Void) async {
		do {
			try await job()
			await sync()
		} catch { problem = error.localizedDescription }
	}
	func edit(_ e: Entry, _ fields: [String: Any]) async { await change { try await api.edit(e.id, fields) } }
	func delete(_ e: Entry) async {
		var gone = [e.id]
		var i = 0
		while i < gone.count {
			gone += children(gone[i]).map(\.id)
			i += 1
		}
		let ids = Set(gone)
		if !e.pending {
			do { try await api.delete(e.id) } catch {
				problem = error.localizedDescription
				return
			}
		}
		await outbox.drop(ids)
		known.entries.removeAll { ids.contains($0.id) }
		known.save(cache)
		if let page, ids.contains(page.id) { stopCapturing() }
		recent.removeAll { ids.contains($0.id) }
		keep(recent, "recent")
		path.removeAll { ids.contains($0) }
		await show()
	}
	func link(_ a: String, _ b: String) async { await change { try await api.link(a, b) } }
	func unlink(_ a: String, _ b: String) async { await change { try await api.unlink(a, b) } }

	// MARK: Syncing

	func sync(announce: Bool = false) async {
		if syncing {
			again = true
			if announce { Toast.show("Saved", "It'll sync in a moment.") }
			return
		}
		syncing = true
		defer { syncing = false }
		repeat {
			again = false
			await send(announce)
			let here = api
			do {
				let fresh = try await here.library()
				guard here === api else {
					again = true
					continue
				}
				known = Snapshot(server: server.absoluteString, entries: fresh.entries, topics: fresh.topics)
				known.save(cache)
				connection = .online
				synced = Date()
			} catch { if here === api { connection = .trouble(error.localizedDescription) } }
			await show()
		} while again
	}

	private func send(_ announce: Bool) async {
		guard let report = await outbox.flush(api) else { return }
		// Keep showing what was just sent until the library comes back with it.
		let ids = Set(known.entries.map(\.id))
		known.entries += report.sent.map(\.entry).filter { !ids.contains($0.id) }.map {
			var e = $0
			e.pending = false
			return e
		}
		if let page, report.missing.contains(page.id) { stopCapturing() }
		if let why = report.refused.first {
			Toast.show("Margin didn't accept something", why + " It's kept in the outbox folder.", bad: true)
		} else if !report.missing.isEmpty {
			Toast.show("That page was deleted", "Your note is under \(Words.everything). Pick a new page.", bad: true)
		} else if announce, report.error != nil {
			Toast.show("Saved on this \(Device.name)", "It'll sync when Margin is reachable.")
		} else if announce, let last = report.sent.last(where: { $0.kind != .page }) {
			Toast.show("Saved to \(last.page?.title ?? Words.everything)", last.kind == .image ? Words.picture : last.text)
		}
	}

	func connect(to url: URL, passcode: String) {
		if url != server {
			// Pages belong to one address, so the old choice means nothing at the new one.
			stopCapturing()
			recent = []
			defaults.removeObject(forKey: "recent")
			known = Snapshot(server: url.absoluteString)
			path = []
		}
		server = url
		defaults.set(url.absoluteString, forKey: "server")
		Passcode.save(passcode)
		api = API(base: url, passcode: { Passcode.read() })
		connection = .unknown
		Task {
			await show()
			await sync()
		}
	}

	#if os(macOS)
	func registerShortcuts() { taken = HotKeys.shared.register(shortcuts) }
	func set(_ action: Action, _ shortcut: Shortcut) {
		shortcuts[action] = shortcut
		keep(Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) }), "shortcuts")
		registerShortcuts()
	}

	var startsAtLogin: Bool {
		get { SMAppService.mainApp.status == .enabled }
		set {
			objectWillChange.send()
			do {
				if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
			} catch { problem = error.localizedDescription }
		}
	}
	#endif
}

/// Pictures, kept on disk by file id. A file's contents never change, so they never go stale.
@MainActor
enum Pictures {
	private static let memory = NSCache<NSString, PlatformImage>()
	private static let folder: URL = {
		let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
			.appendingPathComponent("app.margin.capture\(Profile.id.map { ".\($0)" } ?? "")/pictures")
		try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}()
	static func load(_ e: Entry) async -> PlatformImage? {
		guard let id = e.file("media") else { return PlatformImage(contentsOfFile: Store.shared.outbox.picture(e.id).path) }
		if let hit = memory.object(forKey: id as NSString) { return hit }
		guard let file = await file(id), let image = (try? Data(contentsOf: file)).flatMap({ PlatformImage(data: $0) }) else { return nil }
		memory.setObject(image, forKey: id as NSString)
		return image
	}
	/// A recording or moving picture, on this device's disk so it can play. The ending tells the player what it is.
	static func clip(_ e: Entry) async -> URL? {
		if let kept = e.files.first(where: { $0.role == "media" }) { return await file(kept.id, ending: kept.mime == "image/gif" ? ".gif" : kept.mime == "video/quicktime" ? ".mov" : ".mp4") }
		let waiting = Store.shared.outbox.picture(e.id)
		guard FileManager.default.fileExists(atPath: waiting.path) else { return nil }
		let copy = folder.appendingPathComponent(e.id + ".mp4")
		if !FileManager.default.fileExists(atPath: copy.path) { try? FileManager.default.copyItem(at: waiting, to: copy) }
		return copy
	}
	private static func file(_ id: String, ending: String = "") async -> URL? {
		let file = folder.appendingPathComponent(id + ending)
		if FileManager.default.fileExists(atPath: file.path) { return file }
		guard let data = try? await Store.shared.api.send("/files/\(id)") else { return nil }
		try? data.write(to: file, options: .atomic)
		return file
	}
}
