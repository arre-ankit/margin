import AppKit
import MarginCore
import Security
import ServiceManagement
import SwiftUI

enum Passcode {
	private static var query: [CFString: Any] {
		[
			kSecClass: kSecClassGenericPassword, kSecAttrService: "Margin Capture" + (Store.profile ?? ""),
			kSecAttrAccount: "passcode",
		]
	}
	static func read() -> String? {
		var out: AnyObject?
		var ask = query
		ask[kSecReturnData] = true
		guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
		return String(decoding: data, as: UTF8.self)
	}
	static func save(_ value: String) {
		SecItemDelete(query as CFDictionary)
		guard !value.isEmpty else { return }
		var add = query
		add[kSecValueData] = Data(value.utf8)
		SecItemAdd(add as CFDictionary, nil)
	}
}

enum Route: Hashable {
	case everything, kind(String), topic(String), trash, settings
}

@MainActor
final class Store: ObservableObject {
	/// "Margin", or "Margin Local" for the development copy.
	nonisolated static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Margin"
	nonisolated static let isLocal = Bundle.main.bundleIdentifier?.hasSuffix(".local") == true
	/// A separate, empty library for trying things out: MARGIN_PROFILE=test
	private nonisolated static let trial = ProcessInfo.processInfo.environment["MARGIN_PROFILE"]
	/// Keeps this copy's offline library, pictures and passcode apart from the other's.
	nonisolated static let profile = trial ?? (isLocal ? "local" : nil)
	static let shared = Store()

	enum Connection: Equatable { case unknown, online, trouble(String) }

	@Published private(set) var entries: [Entry] = []
	@Published private(set) var topics: [String] = []
	@Published private(set) var page: Page?
	@Published private(set) var recent: [Page] = []
	@Published private(set) var server: URL
	@Published private(set) var waiting = 0
	@Published private(set) var syncing = false
	@Published private(set) var synced: Date?
	@Published private(set) var connection = Connection.unknown
	@Published private(set) var shortcuts: [Action: Shortcut] = [:]
	@Published private(set) var taken: Set<Action> = []
	/// Save whatever is copied, in any app, while a page is capturing.
	@Published var copies: Bool { didSet { defaults.set(copies, forKey: "copies"); Clipboard.shared.reset() } }

	@Published private(set) var route: Route = .everything
	@Published var path: [String] = []
	@Published var focus: String?
	@Published var creating: Kind?
	@Published var searching = 0
	@Published var problem: String?

	private(set) var api: API
	let outbox: Outbox
	nonisolated static let defaults = trial.flatMap { UserDefaults(suiteName: "app.margin.capture.\($0)") } ?? .standard
	private var defaults: UserDefaults { Self.defaults }
	/// Unsaved typing, kept while Margin is locked.
	var drafts: [String: String] = [:]
	private let cache: URL
	private var known: Snapshot
	private var byID: [String: Entry] = [:]
	private var inside: [String: [Entry]] = [:]
	private var again = false
	private var timer: Timer?

	private init() {
		let store = Self.defaults
		func load<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
			store.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
		}
		// The same library, at the address it moved to.
		let old = "https://interview-prep.ankit992827.workers.dev"
		let moved = store.string(forKey: "server") == old
		if moved { store.set("https://notes.ankitkr.com", forKey: "server") }
		let address = store.string(forKey: "server").flatMap(Clean.server) 
			?? (Bundle.main.object(forInfoDictionaryKey: "MarginServer") as? String).flatMap(Clean.server)
			?? URL(string: "http://localhost:5173")!
		server = address
		api = API(base: address, passcode: { Passcode.read() })
		let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
			.appendingPathComponent("Margin Capture" + (Self.profile.map { " (\($0))" } ?? ""))
		do {
			outbox = try Outbox(folder: home.appendingPathComponent("Outbox"))
		} catch {
			fatalError("Can't create the outbox folder: \(error)")
		}
		cache = home.appendingPathComponent("library.json")
		known = Snapshot.load(cache, server: moved ? old : address.absoluteString)
		if moved {
			known.server = address.absoluteString
			known.save(cache)
		}
		copies = store.bool(forKey: "copies")
		page = load("page", Page.self)
		recent = load("recent", [Page].self) ?? []
		let saved = load("shortcuts", [String: Shortcut].self) ?? [:]
		for action in Action.allCases { shortcuts[action] = saved[action.rawValue] ?? action.standard }
		topics = known.topics
		arrange(known.entries)
	}

	private func keep(_ value: some Encodable, _ key: String) {
		defaults.set(try? JSONEncoder().encode(value), forKey: key)
	}

	func start() {
		registerShortcuts()
		timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
			Task { @MainActor in
				if Store.shared.waiting > 0 || NSApp.isActive { await Store.shared.sync() }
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
		guard sorted != entries else { return }
		byID = Dictionary(sorted.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
		inside = Dictionary(grouping: sorted.filter { $0.parent_id != nil }, by: { $0.parent_id! })
		entries = sorted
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
		route = new
		path = []
	}
	private func visit(_ id: String) { if path.last != id { path.append(id) } }
	func webURL(_ id: String?) -> URL { URL(string: id.map { "/e/\($0)" } ?? "/", relativeTo: server)!.absoluteURL }

	// MARK: Capturing

	func capture(to new: Page) {
		page = new
		recent = Array(([new] + recent.filter { $0.id != new.id }).prefix(5))
		keep(new, "page")
		keep(recent, "recent")
		Clipboard.shared.reset()
	}
	func capture(to e: Entry) { capture(to: Page(id: e.id, title: e.name, book: entry(e.parent_id)?.name)) }
	func stopCapturing() {
		page = nil
		defaults.removeObject(forKey: "page")
	}

	// MARK: Making things. All of it is written to this Mac first, then sent.

	func save(_ capture: Capture, image: Data? = nil) async {
		do { try await outbox.add(capture, image: image) } catch {
			Toast.show("Couldn't save that", error.localizedDescription, bad: true)
			return
		}
		await show()
		await sync(announce: !NSApp.isActive)
	}

	@discardableResult
	func make(
		_ kind: Kind, title: String, topic: String? = nil, parent: Entry? = nil, author: String? = nil, url: String? = nil,
		cover: Int? = nil, chapters: [String] = []
	) async -> Entry {
		var meta = Meta()
		meta.url = url
		meta.author = author
		meta.cover = cover
		var title = title
		if kind == .video, let url, let id = Paste.youtube(url) {
			meta.youtube = id
			if let info = await api.video(id) {
				if title.isEmpty { title = info.title }
				meta.author = info.author
			}
			if title.isEmpty { title = "YouTube video" }
		}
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
			Toast.show("Saved on this Mac", "It'll sync when Margin is reachable.")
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
}

/// Pictures, kept on disk by file id. A file's contents never change, so they never go stale.
@MainActor
enum Pictures {
	private static let memory = NSCache<NSString, NSImage>()
	private static let folder: URL = {
		let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
			.appendingPathComponent("app.margin.capture\(Store.profile.map { ".\($0)" } ?? "")/pictures")
		try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}()
	static func load(_ e: Entry) async -> NSImage? {
		guard let id = e.file("media") else { return NSImage(contentsOf: Store.shared.outbox.picture(e.id)) }
		if let hit = memory.object(forKey: id as NSString) { return hit }
		let file = folder.appendingPathComponent(id)
		var data = try? Data(contentsOf: file)
		if data == nil {
			data = try? await Store.shared.api.send("/files/\(id)")
			try? data?.write(to: file, options: .atomic)
		}
		guard let image = data.flatMap(NSImage.init(data:)) else { return nil }
		memory.setObject(image, forKey: id as NSString)
		return image
	}
}
