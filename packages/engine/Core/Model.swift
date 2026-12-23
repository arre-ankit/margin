import Foundation

public struct Stroke: Codable, Hashable, Sendable {
	public var points: [[Double]]
	public var color: String
	public var size: Double
}

public struct Source: Codable, Hashable, Sendable {
	public var app: String?
	public var title: String?
	public var url: String?
	public init(app: String? = nil, title: String? = nil, url: String? = nil) {
		self.app = app
		self.title = title
		self.url = url
	}
}

/// A chapter of a video, and the second it starts at.
public struct VideoMark: Codable, Hashable, Sendable {
	public var t: Double
	public var title: String
	public init(t: Double, title: String) {
		self.t = t
		self.title = title
	}
}

public struct Meta: Codable, Hashable, Sendable {
	public struct Anchor: Codable, Hashable, Sendable { public var page: Int }
	public var type: String?
	/// The topics after the first, which is the entry's own.
	public var topics: [String]?
	/// The page of its book a chapter starts on.
	public var startPage: Int?
	public var anchor: Anchor?
	public var strokes: [Stroke]?
	public var t: Double?
	public var stage: String?
	public var language: String?
	public var url: String?
	public var html: String?
	public var author: String?
	public var youtube: String?
	/// A video's length in seconds, the day it came out ("2017-10-05"), and its own chapters.
	public var length: Double?
	public var published: String?
	public var chapters: [VideoMark]?
	/// "to", "watching" or "done". Nothing means it's still to watch.
	public var watch: String?
	/// A LeetCode problem's name in its address, and what LeetCode says about it. Its number isn't always digits.
	public var leetcode: String?
	public var number: String?
	public var difficulty: String?
	public var patterns: [String]?
	public var example: String?
	/// Your one-line reminder of how a problem is solved.
	public var trick: String?
	/// How a try at a problem went: "alone", "hint" or "saw".
	public var result: String?
	/// The width and height of a find's picture, so the wall can leave room before it loads.
	public var size: [Double]?
	/// Open Library's number for a book's cover.
	public var cover: Int?
	public var source: Source?
	/// Where the rest of a merged note came from.
	public var sources: [Source]?
	/// A highlight worth remembering above the rest.
	public var key: Bool?
	/// The highlight is Markdown, because it was copied with tables, lists or other formatting.
	public var rich: Bool?
	public init() {}
}

public struct FileInfo: Codable, Hashable, Sendable {
	public var id: String
	public var role: String
	public var mime: String?
}

/// Anything in the library: a page, a book, a chapter, a video, a problem, or a snippet inside one.
public struct Entry: Codable, Identifiable, Hashable, Sendable {
	public var id: String
	public var kind: String
	public var parent_id: String?
	public var topic: String?
	public var title: String
	public var body: String
	public var extra: String
	public var meta: Meta
	public var position: Int
	public var created_at: Double
	public var files: [FileInfo]
	/// Made on this Mac and not in Margin yet.
	public var pending = false

	enum CodingKeys: String, CodingKey {
		case id, kind, parent_id, topic, title, body, extra, meta, position, created_at, files
	}
	public init(
		id: String, kind: String, parent: String? = nil, topic: String? = nil, title: String = "", body: String = "",
		extra: String = "", meta: Meta = Meta(), position: Int = 0, date: Date = Date(), pending: Bool = false
	) {
		self.id = id
		self.kind = kind
		parent_id = parent
		self.topic = topic
		self.title = title
		self.body = body
		self.extra = extra
		self.meta = meta
		self.position = position
		created_at = date.timeIntervalSince1970 * 1000
		files = []
		self.pending = pending
	}
	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		id = try c.decode(String.self, forKey: .id)
		kind = try c.decode(String.self, forKey: .kind)
		parent_id = try c.decodeIfPresent(String.self, forKey: .parent_id)
		topic = try c.decodeIfPresent(String.self, forKey: .topic)
		title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
		body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
		extra = try c.decodeIfPresent(String.self, forKey: .extra) ?? ""
		// Details written by a newer web app shouldn't stop the entry itself from showing.
		meta = (try? c.decodeIfPresent(Meta.self, forKey: .meta)) ?? Meta()
		position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
		created_at = try c.decodeIfPresent(Double.self, forKey: .created_at) ?? 0
		files = (try? c.decodeIfPresent([FileInfo].self, forKey: .files)) ?? []
	}

	public var date: Date { Date(timeIntervalSince1970: created_at / 1000) }
	/// The highlight as Markdown, if it has a shape worth drawing. Tables saved as plain text count too.
	public var shape: String? { meta.rich == true ? extra : Rich.table(tabs: extra) }
	public var isSnippet: Bool { kind == "snippet" }
	/// Something kept because you like it. Finds have a side of their own.
	public var isFind: Bool { kind == "find" }
	/// The site a link leads to.
	public var host: String? { meta.url.flatMap { URL(string: $0)?.host() }.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } }
	public var watch: String { meta.watch ?? "to" }
	/// The LeetCode problem this page is about. Pages from before Margin looked them up only have the address.
	public var leetcode: String? { kind == "problem" ? meta.leetcode ?? meta.url.flatMap(Paste.leetcode) : nil }
	public func file(_ role: String) -> String? { files.first { $0.role == role }?.id }
	/// Markdown as the words you'd read out.
	public var plain: String {
		(body.isEmpty ? extra : body)
			.replacingOccurrences(of: #"(?m)^[|\s:-]+$|^\s*(?:\||#+ |```\w*)"#, with: "", options: .regularExpression)
			.replacingOccurrences(of: #"\s*(?:(?<!\\)\||\t)\s*"#, with: " · ", options: .regularExpression)
			.replacingOccurrences(of: #"\\([\\`*\[\]<|_.)#+>-])"#, with: "$1", options: .regularExpression)
			.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
			.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
			.trimmingCharacters(in: CharacterSet(charactersIn: "#*>_ ·"))
	}
	public var name: String {
		if !title.isEmpty { return title }
		if isFind, let host { return host }
		let text = plain
		if !text.isEmpty { return String(text.prefix(90)) }
		if meta.result != nil { return "Try" }
		switch meta.type {
		case "image": return "Picture"
		case "ink", "drawing": return "Drawing"
		default: return "Untitled"
		}
	}
}

/// The page captures are being saved to.
public struct Page: Codable, Hashable, Sendable {
	public var id: String
	public var title: String
	/// What it sits in, if anything. (Named for the first version, which only knew books.)
	public var book: String?
	public init(id: String, title: String, book: String? = nil) {
		self.id = id
		self.title = title
		self.book = book
	}
}

/// The last copy of the library this Mac saw, so the app opens instantly and works offline.
public struct Snapshot: Codable, Sendable {
	public var server: String
	public var entries: [Entry]
	public var topics: [String]
	public init(server: String, entries: [Entry] = [], topics: [String] = []) {
		self.server = server
		self.entries = entries
		self.topics = topics
	}
	public static func load(_ file: URL, server: String) -> Snapshot {
		guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Snapshot.self, from: data),
			saved.server == server
		else { return Snapshot(server: server) }
		return saved
	}
	public func save(_ file: URL) { try? JSONEncoder().encode(self).write(to: file, options: .atomic) }

	/// Margin's copy, with whatever is still waiting on this Mac laid on top.
	public static func merge(_ known: [Entry], waiting: [Capture]) -> [Entry] {
		var all = known
		var at = Dictionary(uniqueKeysWithValues: known.enumerated().map { ($1.id, $0) })
		for capture in waiting {
			// A screenshot's entry can reach Margin before its picture does.
			if let index = at[capture.id] {
				all[index].pending = true
				continue
			}
			var entry = capture.entry
			// Things take on the topic of whatever they sit in, as they do in Margin.
			if let parent = entry.parent_id, let index = at[parent] { entry.topic = all[index].topic }
			at[entry.id] = all.count
			all.append(entry)
		}
		return all
	}
}

public enum Videos {
	/// A video's own chapters, each with the notes written during it. Notes without a time come first, under no chapter.
	public static func outline(_ notes: [Entry], _ marks: [VideoMark]) -> [(mark: VideoMark?, notes: [Entry])] {
		let marks = marks.sorted { $0.t < $1.t }
		var out: [(mark: VideoMark?, notes: [Entry])] = [(nil, [])] + marks.map { ($0, []) }
		for n in notes {
			let at = n.meta.t.flatMap { t in marks.lastIndex { $0.t <= t } }
			out[at.map { $0 + 1 } ?? 0].notes.append(n)
		}
		return out
	}
	/// The topic you gave this channel's last video, or a topic the title names.
	public static func topic(title: String, author: String, in entries: [Entry], topics: [String]) -> String? {
		if !author.isEmpty, let last = entries.filter({ $0.kind == "video" && $0.meta.author == author && $0.topic != nil })
			.max(by: { $0.created_at < $1.created_at })
		{
			return last.topic
		}
		return topics.first { title.range(of: "\\b\(NSRegularExpression.escapedPattern(for: $0))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
	}
}

public enum Problems {
	/// The part of a problem's page that holds its tries.
	public static let stage = "first"
	/// The day to solve a problem again, or nothing before the first try. Going the same way on several days in a row
	/// moves along that result's days; anything else starts over. The website has the same rule in problems.ts.
	public static func again(_ tries: [Entry], days: [String: [Int]], calendar: Calendar = .current) -> Date? {
		var last: Entry?
		var step = 0
		for t in tries.sorted(by: { $0.created_at < $1.created_at }) where days[t.meta.result ?? ""]?.isEmpty == false {
			if let last, last.meta.result == t.meta.result {
				if !calendar.isDate(last.date, inSameDayAs: t.date) { step += 1 }
			} else {
				step = 0
			}
			last = t
		}
		guard let last, let all = days[last.meta.result ?? ""] else { return nil }
		return calendar.date(byAdding: .day, value: all[min(step, all.count - 1)], to: calendar.startOfDay(for: last.date))
	}
}

public enum Paste {
	/// One chapter per line. Copes with a contents page pasted straight from a shop or a PDF.
	public static func chapters(_ text: String) -> [String] {
		Array(
			text.split(whereSeparator: \.isNewline).map { line in
				[#"^\s*(?:[Cc]hapter\s+)?\d{1,2}\s*[.:)\-–]\s*"#, #"^\s*[-•*]\s+"#, #"(?:\s*\.{2,}\s*|\s{2,}|\t)\d{1,4}\s*$"#]
					.reduce(String(line)) { $0.replacingOccurrences(of: $1, with: "", options: .regularExpression) }
					.trimmingCharacters(in: .whitespaces)
			}.filter { !$0.isEmpty }.prefix(100))
	}
	public static func youtube(_ text: String) -> String? {
		match(text, #"(?:youtube\.com/(?:watch\?(?:\S*&)?v=|shorts/|live/|embed/)|youtu\.be/)([\w-]{11})"#)
	}
	/// Where a shared link starts: "…?t=95", "…&t=1m35s".
	public static func start(_ text: String) -> Double? {
		guard let raw = match(text, #"[?&#](?:t|start)=((?:\d+h)?(?:\d+m)?(?:\d+s?)?)(?:&|#|\s|$)"#), !raw.isEmpty else { return nil }
		var total = 0.0
		var digits = ""
		for c in raw {
			if c.isNumber { digits.append(c) } else {
				total += (Double(digits) ?? 0) * (c == "h" ? 3600 : c == "m" ? 60 : 1)
				digits = ""
			}
		}
		total += Double(digits) ?? 0
		return total > 0 ? total : nil
	}
	/// "two-sum" from a LeetCode problem's address.
	public static func leetcode(_ text: String) -> String? {
		match(text, #"(?i)leetcode\.com/(?:contest/[\w-]+/)?problems/([\w-]+)"#)?.lowercased()
	}
	/// Where a link belongs, if its address already says so: one of the finds in words.json. The website has the same rule in finds.ts.
	/// Otherwise the page has to be read first, which Margin's server does.
	public static func find(_ link: String) -> String? {
		func has(_ pattern: String) -> Bool { link.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
		if has(#"^https?://[^/]+/[^?#]*\.(gif|gifv|mp4|m4v|mov|webm|png|jpe?g|webp|avif|heic)([?#]|$)"#) { return "inspiration" }
		if has(#"^https?://[^?#]*/skill\.md([?#]|$)"#) || has(#"^https?://(www\.)?github\.com/[^/?#]+/([\w.]+-)*skills?([-/?#]|$)"#) { return "skill" }
		guard let host = URL(string: link)?.host()?.lowercased() else { return nil }
		return Sites.all.first { $0.hosts.contains { ".\(host)".hasSuffix(".\($0)") } }?.find
	}
	/// Whether opening it means watching it.
	public static func plays(_ link: String) -> Bool {
		youtube(link) != nil || link.range(of: #"^https?://([^/]*\.)?(vimeo|loom)\.com/"#, options: [.regularExpression, .caseInsensitive]) != nil
	}
	/// The command that installs a skill, worked out from where it lives.
	public static func install(_ link: String) -> String? {
		guard let at = parts(link, #"(?i)^https?://(?:www\.)?(skills\.sh|github\.com)/([\w.-]+)/([\w.-]+)(?:/([^?#]*))?"#) else { return nil }
		let skill = at[0]?.lowercased() == "skills.sh" ? match(at[3] ?? "", #"^([\w.-]+)/?$"#) : match(at[3] ?? "", #"(?i)/([\w.-]+)/skill\.md$"#)
		return "npx skills add https://github.com/\(at[1]!)/\(at[2]!)" + (skill.map { " --skill \($0)" } ?? "")
	}
	/// Skills are often passed around as the command that installs them. This is the page it stands for.
	public static func page(ofCommand text: String) -> URL? {
		let command = #"(?i)^\s*(?:\$\s*)?(?:npx|bunx|pnpm dlx|yarn dlx)\s+(?:-y\s+)?skills(?:@\S+)?\s+add\s+(?:https://github\.com/)?([\w.-]+)/([\w.-]+?)(?:\.git)?(?:@([\w.-]+))?(?:\s+(.*))?\s*$"#
		guard let at = parts(text, command) else { return nil }
		let skill = at[2] ?? at[3].flatMap { match($0, #"(?:^|\s)(?:--skill|-s)[\s=]+([\w.-]+)"#) }
		return URL(string: skill.map { "https://skills.sh/\(at[0]!)/\(at[1]!)/\($0)" } ?? "https://github.com/\(at[0]!)/\(at[1]!)")
	}
	/// A skill file starts with settings, or at least a heading.
	public static func isSkill(_ text: String) -> Bool {
		text.range(of: #"\A\s*(?:---\n[\s\S]*?\bname:|# )"#, options: .regularExpression) != nil
	}
	/// A skill file says its own name near the top. Otherwise its first line does.
	public static func name(ofSkill text: String) -> String {
		let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline).prefix(12)
		let name = lines.first { $0.hasPrefix("name:") }?.dropFirst(5) ?? lines.first ?? ""
		return String(name.trimmingCharacters(in: CharacterSet(charactersIn: "#\"' ")).prefix(80))
	}
	/// Without the settings a skill file starts with.
	public static func words(ofSkill text: String) -> String {
		text.replacingOccurrences(of: #"\A---\n[\s\S]*?\n---\n"#, with: "", options: .regularExpression)
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}
	public static func link(_ text: String) -> URL? {
		let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let start = text.range(of: #"^https?://(?=\S+$)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
		// A phone's keyboard likes to write "HTTPS".
		return URL(string: text[start].lowercased() + text[start.upperBound...])
	}
	/// Every group in a pattern, or nothing if it doesn't fit.
	private static func parts(_ text: String, _ pattern: String) -> [String?]? {
		guard let regex = try? NSRegularExpression(pattern: pattern), let hit = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
		return (1..<hit.numberOfRanges).map { Range(hit.range(at: $0), in: text).map { String(text[$0]) } }
	}
	private static func match(_ text: String, _ pattern: String) -> String? {
		guard let regex = try? NSRegularExpression(pattern: pattern),
			let hit = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
			let range = Range(hit.range(at: 1), in: text)
		else { return nil }
		return String(text[range])
	}
}
