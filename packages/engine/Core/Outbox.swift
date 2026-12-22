import Foundation

/// Something made on this Mac on its way to Margin: a new page, or a snippet for one.
public struct Capture: Codable, Equatable, Sendable {
	public enum Kind: String, Codable, Sendable { case quote, code, text, image, link, page }
	public var id: String
	public var kind: Kind
	public var text: String
	public var page: Page?
	public var source: Source?
	public var date: Date
	/// Set when this is a page rather than a snippet.
	public var made: Entry?
	public var stage: String?
	public var url: String?
	public var language: String?
	public var rich: Bool?
	/// How far into a video this was saved, in seconds.
	public var t: Double?
	/// How a try at a problem went.
	public var result: String?
	/// What kind of file goes with it, like "video/mp4". Nothing for a screenshot in your notes, which is always a picture.
	public var media: String?
	/// What you added about it while saving.
	public var own: String?

	public init(
		kind: Kind, text: String, page: Page?, source: Source? = nil, stage: String? = nil, url: String? = nil,
		language: String? = nil, rich: Bool? = nil
	) {
		id = UUID().uuidString.lowercased()
		self.kind = kind
		self.text = text
		self.page = page
		self.source = source
		self.stage = stage
		self.url = url
		self.language = language
		self.rich = rich
		date = Date()
	}
	/// A new page for a YouTube video.
	public static func video(_ id: String, title: String? = nil, topic: String? = nil, details: API.Video?) -> Capture {
		var meta = Meta()
		meta.youtube = id
		meta.url = "https://www.youtube.com/watch?v=\(id)"
		if let author = details?.author, !author.isEmpty { meta.author = author }
		meta.length = details?.length
		meta.published = details?.published
		meta.chapters = details?.chapters
		let topic = topic?.trimmingCharacters(in: .whitespaces)
		return Capture(
			page: Entry(
				id: UUID().uuidString.lowercased(), kind: "video", topic: topic?.isEmpty == false ? topic : nil,
				// Margin knows this name, and replaces it once it has looked the video up.
				title: [title, details?.title].compactMap { $0 }.first { !$0.isEmpty } ?? "YouTube video", meta: meta, pending: true))
	}
	/// A new page for a LeetCode problem.
	public static func problem(_ slug: String, topic: String? = nil, details: API.Problem?) -> Capture {
		var meta = Meta()
		meta.leetcode = slug
		meta.url = "https://leetcode.com/problems/\(slug)/"
		meta.number = details?.number
		meta.difficulty = details?.difficulty
		meta.patterns = details?.patterns
		meta.example = details?.example
		let topic = topic?.trimmingCharacters(in: .whitespaces) ?? ""
		return Capture(
			page: Entry(
				id: UUID().uuidString.lowercased(), kind: "problem", topic: topic.isEmpty ? "DSA" : topic,
				// Without a title, Margin fills in the real one once it has looked the problem up.
				title: details?.title ?? Self.title(slug), meta: meta, pending: true))
	}
	/// Something you like: a link, a file (its kind in `media`), or some words. Without a type, Margin picks one once it has read the page.
	public static func find(_ type: String?, title: String = "", why: String = "", url: String? = nil, words: String = "", media: String? = nil, size: [Double]? = nil)
		-> Capture
	{
		var meta = Meta()
		meta.type = type
		meta.url = url
		meta.size = size
		var made = Capture(
			page: Entry(
				id: UUID().uuidString.lowercased(), kind: "find", title: title, body: why.trimmingCharacters(in: .whitespacesAndNewlines),
				extra: words, meta: meta, pending: true))
		made.media = media
		return made
	}
	/// The name an address suggests: "Two Sum". Margin's server makes the same one, and knows to replace it.
	static func title(_ slug: String) -> String {
		slug.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
	}
	public init(page entry: Entry) {
		id = entry.id
		kind = .page
		text = ""
		made = entry
		page = entry.parent_id.map { Page(id: $0, title: "") }
		date = entry.date
	}

	/// Words from another app. Keeps tables and lists, and makes a code note out of a lone block of code.
	public static func words(
		_ raw: String, html: String? = nil, isCode: Bool = false, isPDF: Bool = false, page: Page?, source: Source? = nil
	) -> Capture {
		if isCode { return Capture(kind: .code, text: short(raw), page: page, source: source) }
		// Pages in a PDF are only made to look like tables and headings, so their formatting misleads.
		guard !isPDF, let shaped = html.flatMap(Rich.markdown) ?? Rich.table(tabs: raw) else {
			return Capture(kind: .quote, text: short(Clean.quote(raw, fromPDF: isPDF)), page: page, source: source)
		}
		let blocks = Rich.read(shaped)
		if blocks.count == 1, case .code(let language, let code) = blocks[0] {
			return Capture(kind: .code, text: short(code), page: page, source: source, language: language.isEmpty ? nil : language)
		}
		return Capture(kind: .quote, text: short(shaped), page: page, source: source, rich: true)
	}
	/// Margin keeps up to 20,000 characters of a highlight. Cut between lines, so a table never ends mid-row.
	private static func short(_ text: String) -> String {
		guard text.count > 20_000 else { return text }
		let cut = text.prefix(20_000)
		return String(cut.lastIndex(of: "\n").map { cut[..<$0] } ?? cut)
	}

	/// What this will look like once it's in Margin.
	public var entry: Entry {
		if var made {
			made.pending = true
			return made
		}
		var meta = Meta()
		meta.type = kind.rawValue
		meta.source = source
		meta.stage = stage
		meta.url = url
		meta.rich = rich
		meta.t = t
		meta.result = result
		if kind == .code { meta.language = language ?? "Other" }
		// A highlight is someone else's words, so it goes in `extra`; `body` is for your own.
		return Entry(
			id: id, kind: "snippet", parent: page?.id, title: kind == .link ? text : "",
			body: kind == .quote || kind == .link ? own ?? "" : text, extra: kind == .quote ? text : "", meta: meta, date: date,
			pending: true)
	}

	func payload(orphan: Bool) throws -> Data {
		struct Body: Encodable {
			var id: String, kind: String, parent_id: String?, topic: String?, title: String, body: String, extra: String
			var meta: Meta, position: Int
		}
		let e = entry
		return try JSONEncoder().encode(
			Body(
				id: e.id, kind: e.kind, parent_id: orphan ? nil : e.parent_id, topic: e.topic, title: e.title, body: e.body,
				extra: e.extra, meta: e.meta, position: e.position))
	}
}

/// Every capture is written to disk before it is sent, and only removed once Margin has it.
/// Closing the lid, losing the network or quitting never loses one.
public actor Outbox {
	public struct Report: Sendable {
		public var sent: [Capture] = []
		/// Pages that had been deleted. Their captures were saved without one.
		public var missing: Set<String> = []
		/// Margin will never accept these; they're kept in the "Not accepted" folder.
		public var refused: [String] = []
		public var waiting = 0
		public var error: APIError?
	}

	public nonisolated let folder: URL
	private var busy = false
	private var again = false

	public init(folder: URL) throws {
		self.folder = folder
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
	}

	private func json(_ id: String) -> URL { folder.appendingPathComponent(id + ".json") }

	public func add(_ capture: Capture, image: Data? = nil) throws {
		// The picture goes first: the .json is what makes a capture count as queued.
		if let image { try image.write(to: picture(capture.id), options: .atomic) }
		try JSONEncoder().encode(capture).write(to: json(capture.id), options: .atomic)
	}

	/// The same for a file too big to hold in memory.
	public func add(_ capture: Capture, file: URL) throws {
		try? FileManager.default.removeItem(at: picture(capture.id))
		try FileManager.default.copyItem(at: file, to: picture(capture.id))
		try add(capture)
	}

	public func drop(_ ids: Set<String>) {
		for id in ids {
			try? FileManager.default.removeItem(at: json(id))
			try? FileManager.default.removeItem(at: picture(id))
		}
	}

	public func waiting() -> [Capture] {
		let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
		return files.filter { $0.pathExtension == "json" }
			.compactMap { try? JSONDecoder().decode(Capture.self, from: Data(contentsOf: $0)) }
			.sorted { $0.date < $1.date }
	}

	/// Send everything that's waiting, oldest first. Returns nil if a send is already running;
	/// that one picks up whatever was added meanwhile.
	public func flush(_ api: API) async -> Report? {
		if busy {
			again = true
			return nil
		}
		busy = true
		defer { busy = false }
		var report = Report()
		repeat {
			again = false
			for capture in waiting() {
				do {
					if try await send(capture, api), let page = capture.page { report.missing.insert(page.id) }
					try? FileManager.default.removeItem(at: json(capture.id))
					try? FileManager.default.removeItem(at: picture(capture.id))
					report.sent.append(capture)
				} catch APIError.refused(let why) {
					setAside(capture.id)
					report.refused.append(why)
				} catch {
					report.error = error as? APIError ?? .server(error.localizedDescription)
					report.waiting = waiting().count
					return report
				}
			}
		} while again
		report.waiting = waiting().count
		return report
	}

	public nonisolated func picture(_ id: String) -> URL { folder.appendingPathComponent(id + ".png") }

	private func send(_ capture: Capture, _ api: API) async throws -> Bool {
		var orphaned = false
		do {
			_ = try await api.send("/entries", "POST", body: capture.payload(orphan: false))
		} catch APIError.gone where capture.page != nil {
			_ = try await api.send("/entries", "POST", body: capture.payload(orphan: true))
			orphaned = true
		}
		if let media = capture.media {
			let file = picture(capture.id)
			guard FileManager.default.fileExists(atPath: file.path) else { throw APIError.refused("The file for a find is missing.") }
			do {
				_ = try await api.send("/entries/\(capture.id)/files/media?name=find.\(Self.ending(media))", "PUT", type: media, file: file)
			} catch APIError.gone { throw APIError.refused("A find was deleted before its file arrived.") }
		} else if capture.kind == .image {
			guard let image = try? Data(contentsOf: picture(capture.id)) else {
				throw APIError.refused("The screenshot file is missing.")
			}
			// Photos are JPEG, which starts with these two bytes.
			let isPhoto = image.starts(with: [0xFF, 0xD8])
			do {
				_ = try await api.send(
					"/entries/\(capture.id)/files/media?name=\(isPhoto ? "photo.jpg" : "screenshot.png")", "PUT", body: image,
					type: isPhoto ? "image/jpeg" : "image/png")
			} catch APIError.gone {
				// Its entry was deleted before the picture got there. Keep the picture instead of retrying forever.
				throw APIError.refused("A screenshot's note was deleted before the picture arrived.")
			}
		}
		return orphaned
	}

	private static func ending(_ mime: String) -> String {
		switch mime {
		case "image/gif": "gif"
		case "image/jpeg": "jpg"
		case "image/png": "png"
		default: "mp4"
		}
	}

	private func setAside(_ id: String) {
		let kept = folder.appendingPathComponent("Not accepted")
		try? FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
		for file in [json(id), picture(id)] {
			try? FileManager.default.moveItem(at: file, to: kept.appendingPathComponent(file.lastPathComponent))
		}
	}
}

public enum Clean {
	static let editors: Set<String> = [
		"com.microsoft.VSCode", "com.apple.dt.Xcode", "com.apple.Terminal", "com.googlecode.iterm2",
		"com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.sublimetext.4", "com.mitchellh.ghostty",
	]
	public static func isEditor(_ bundle: String?) -> Bool {
		guard let bundle else { return false }
		return editors.contains(bundle) || bundle.hasPrefix("com.jetbrains.")
	}

	/// PDFs break a sentence at every printed line. Join those back up, but keep real paragraphs.
	public static func quote(_ text: String, fromPDF: Bool) -> String {
		var out = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
			.replacingOccurrences(of: "\u{2029}", with: "\n").replacingOccurrences(of: "\u{2028}", with: "\n")
		if fromPDF {
			out = out.replacingOccurrences(of: #"(?<=\p{Ll})-\n(?=\p{Ll})"#, with: "", options: .regularExpression)
			out = out.replacingOccurrences(of: #"(?<!\n)[ \t]*\n(?!\s*\n)[ \t]*"#, with: " ", options: .regularExpression)
		}
		out = out.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
		return out.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	/// Accepts what people type: "margin.example.com", "localhost:5173", a pasted page address.
	public static func server(_ typed: String) -> URL? {
		var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
		if text.isEmpty { return nil }
		let typedScheme = text.contains("://")
		if !typedScheme { text = "https://" + text }
		guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty else { return nil }
		let local = host == "localhost" || host == "127.0.0.1"
		if local && !typedScheme { parts.scheme = "http" }
		// The passcode is sent here, so anything beyond this Mac has to be encrypted.
		guard parts.scheme == "https" || (parts.scheme == "http" && local) else { return nil }
		parts.path = ""
		parts.query = nil
		parts.fragment = nil
		return parts.url
	}
}
