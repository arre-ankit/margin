import Foundation

public enum APIError: LocalizedError, Equatable {
	case offline
	case locked(String)
	case gone
	case refused(String)
	case server(String)

	public var errorDescription: String? {
		switch self {
		case .offline: "Can't reach Margin. Check the address in Settings, and that the app is running."
		case .locked(let why): why
		case .gone: "That page no longer exists."
		case .refused(let why), .server(let why): why
		}
	}
}

public actor API {
	private let base: URL
	private let passcode: @Sendable () -> String?
	private let session: URLSession

	public init(base: URL, passcode: @escaping @Sendable () -> String?, session: URLSession? = nil) {
		self.base = base
		self.passcode = passcode
		if let session {
			self.session = session
		} else {
			let config = URLSessionConfiguration.default
			config.timeoutIntervalForRequest = 20
			config.requestCachePolicy = .reloadIgnoringLocalCacheData
			self.session = URLSession(configuration: config)
		}
	}

	private struct Failure: Decodable {
		let error: String
		let code: String?
	}

	private func once(_ path: String, _ method: String, _ body: Data?, _ type: String, file: URL? = nil) async throws -> Data {
		var request = URLRequest(url: URL(string: "/api" + path, relativeTo: base)!)
		request.httpMethod = method
		if let body { request.httpBody = body }
		if body != nil || file != nil { request.setValue(type, forHTTPHeaderField: "content-type") }
		let data: Data
		let response: URLResponse
		do {
			// A recording is read from the disk as it goes, since the share sheet has little memory.
			(data, response) = if let file { try await session.upload(for: request, fromFile: file) } else { try await session.data(for: request) }
		} catch {
			throw APIError.offline
		}
		let status = (response as? HTTPURLResponse)?.statusCode ?? 0
		let failure = try? JSONDecoder().decode(Failure.self, from: data)
		switch status {
		case 200..<300: return data
		case 401, 503: throw APIError.locked(failure?.error ?? "Margin is locked.")
		// Only Margin's own answer means the page is gone; anything else is a wrong address.
		case 404 where failure != nil: throw APIError.gone
		// A limit passes, so whatever is waiting stays waiting.
		case 429: throw APIError.server(failure?.error ?? "Margin asked to wait. Try again later.")
		case 400, 413: throw APIError.refused(failure?.error ?? "Margin didn't accept that.")
		default: throw APIError.server(failure?.error ?? "Margin answered with error \(status). Check the address in Settings.")
		}
	}

	public func send(
		_ path: String, _ method: String = "GET", body: Data? = nil, type: String = "application/json", file: URL? = nil
	) async throws -> Data {
		do {
			return try await once(path, method, body, type, file: file)
		} catch APIError.locked {
			guard let code = passcode(), !code.isEmpty else {
				throw APIError.locked("Add your passcode in Settings.")
			}
			_ = try await once("/login", "POST", try JSONEncoder().encode(["passcode": code]), "application/json")
			return try await once(path, method, body, type, file: file)
		}
	}

	private struct Topic: Decodable { let name: String }
	private struct Loose: Decodable {
		let entry: Entry?
		init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
	}

	/// The whole library, newest first. Margin hands it out 200 entries at a time.
	public func library() async throws -> (entries: [Entry], topics: [String]) {
		// Margin only gives finds when asked, so they never mix with notes by accident.
		async let finds = shelf("find")
		async let names = JSONDecoder().decode([Topic].self, from: send("/topics")).map(\.name)
		var all: [Entry] = []
		var seen: Set<String> = []
		var before = ""
		while true {
			let rows = try await JSONDecoder().decode([Loose].self, from: send("/entries" + before))
			let entries = rows.compactMap(\.entry)
			let fresh = entries.filter { seen.insert($0.id).inserted }
			all += fresh
			guard rows.count >= 200, let last = entries.last, !fresh.isEmpty else { break }
			before = "?before=\(Int(last.created_at))"
		}
		return (all + (try await finds).filter { seen.insert($0.id).inserted }, try await names)
	}

	/// Every video, every problem or every find.
	public func shelf(_ kind: String) async throws -> [Entry] {
		try await JSONDecoder().decode([Loose].self, from: send("/entries?kind=\(kind)")).compactMap(\.entry)
	}

	public func edit(_ id: String, _ fields: [String: Any]) async throws {
		_ = try await send("/entries/\(id)", "PATCH", body: JSONSerialization.data(withJSONObject: fields))
	}
	public struct Merged: Decodable, Sendable {
		/// The note that holds both now, and the one that went to the trash.
		public let id: String, gone: String
	}
	/// Joins two notes from the same page, in this order.
	public func merge(_ first: String, _ second: String) async throws -> Merged {
		try await JSONDecoder().decode(Merged.self, from: send("/entries/\(first)/merge", "POST", body: JSONEncoder().encode(["with": second])))
	}
	public func unmerge(_ gone: String) async throws { _ = try await send("/entries/\(gone)/unmerge", "POST") }
	public func delete(_ id: String) async throws { _ = try await send("/entries/\(id)", "DELETE") }

	public struct Trashed: Decodable, Identifiable, Sendable {
		public let id: String
		public let entry: Entry
		public let from: String?
		public let inside: Int
		public let deleted: Date
		enum Keys: String, CodingKey { case parent_title, inside, deleted_at }
		public init(from decoder: Decoder) throws {
			entry = try Entry(from: decoder)
			id = entry.id
			let c = try decoder.container(keyedBy: Keys.self)
			from = try c.decodeIfPresent(String.self, forKey: .parent_title)
			inside = try c.decodeIfPresent(Int.self, forKey: .inside) ?? 0
			deleted = Date(timeIntervalSince1970: try c.decode(Double.self, forKey: .deleted_at) / 1000)
		}
	}
	public struct Trash: Decodable, Sendable {
		public let days: Int
		public let entries: [Trashed]
	}
	public func trash() async throws -> Trash { try await JSONDecoder().decode(Trash.self, from: send("/trash")) }
	public func restore(_ id: String) async throws { _ = try await send("/trash/\(id)/restore", "POST") }
	public func destroy(_ id: String) async throws { _ = try await send("/trash/\(id)", "DELETE") }

	private struct Detail: Decodable { let links: [Link] }
	public struct Link: Decodable, Sendable {
		public let id: String
		/// The note inside this page that the link was made on, if it wasn't the page itself.
		public let via: String?
	}
	/// What's linked to an entry, and what looks related but isn't linked yet.
	public func connections(_ id: String) async throws -> (linked: [Link], related: [Entry]) {
		async let detail = JSONDecoder().decode(Detail.self, from: send("/entries/\(id)"))
		async let near = JSONDecoder().decode([Loose].self, from: send("/entries/\(id)/related"))
		return try await (detail.links, near.compactMap(\.entry))
	}
	public func link(_ a: String, _ b: String) async throws {
		_ = try await send("/links", "POST", body: JSONEncoder().encode(["a": a, "b": b]))
	}
	public func unlink(_ a: String, _ b: String) async throws { _ = try await send("/links/\(a)/\(b)", "DELETE") }

	public struct Book: Decodable, Identifiable, Hashable, Sendable {
		public let key: String, title: String, author: String
		public let year: Int?, cover: Int?
		public var id: String { key }
	}
	public struct Chapters: Decodable, Sendable {
		public let chapters: [String]
		public let source: String?
	}
	private static func query(_ items: [String: String]) -> String {
		// "+" would arrive as a space, so C++ needs it spelled out.
		let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
		return items.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }.joined(separator: "&")
	}
	public func books(_ text: String) async throws -> [Book] {
		try await JSONDecoder().decode([Book].self, from: send("/books?" + Self.query(["q": text])))
	}
	public func chapters(of book: Book) async throws -> Chapters {
		let query = Self.query(["title": book.title, "author": book.author])
		return try await JSONDecoder().decode(Chapters.self, from: send("/books/\(book.key)/chapters?\(query)"))
	}

	public struct Video: Decodable, Sendable {
		public let title: String, author: String
		public let length: Double?, published: String?, chapters: [VideoMark]?
	}
	/// Nothing if it can't be looked up now. Margin fills the details in later by itself.
	public func video(_ id: String) async -> Video? {
		guard let data = try? await send("/youtube/\(id)"), let v = try? JSONDecoder().decode(Video.self, from: data), !v.title.isEmpty
		else { return nil }
		return v
	}

	public struct Problem: Decodable, Sendable {
		public let title: String
		public let number: String?, difficulty: String?, patterns: [String]?, example: String?
	}
	/// The same for a LeetCode problem.
	public func problem(_ slug: String) async -> Problem? {
		guard let data = try? await send("/leetcode/\(slug)"), let p = try? JSONDecoder().decode(Problem.self, from: data), !p.title.isEmpty
		else { return nil }
		return p
	}
}
