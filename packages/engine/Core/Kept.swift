import Foundation

extension Entry {
	/// The first topic decides where something stands. The others are in its details.
	public var topics: [String] { (topic.map { [$0] } ?? []) + (meta.topics ?? []) }
	public func isAbout(_ topic: String?) -> Bool { topic == nil || topics.contains(topic!) }
	/// Whether it's in your own words, rather than something you highlighted.
	public var isOwn: Bool { meta.type != "quote" || !body.isEmpty }
}

/// A book's chapters in order, and how much of its page edge each one takes. The website has the same rules in edge.ts.
public struct PageEdge {
	public struct Span {
		public let chapter: Entry
		public let number: Int
		public let share: Double
	}
	public let spans: [Span]
	/// The narrowest a chapter can be and still show its name.
	public static let room = 80.0
	public static let gap = 3.0

	/// With the page each chapter starts on, longer chapters are thicker. Without, they're equal.
	public init(chapters: [Entry]) {
		let all = chapters.sorted { $0.position < $1.position }
		let starts = all.map { $0.meta.startPage ?? 0 }
		let byPage = zip(starts, [0] + starts).allSatisfy { $0 > $1 }
		// Nobody says where the last chapter ends, so it's as long as the others usually are.
		let last = starts.last ?? 0
		let ends = starts.dropFirst() + [last + max(10, Int((Double(last) / Double(max(1, all.count))).rounded()))]
		let pages = Double((ends.last ?? 0) - (starts.first ?? 0))
		spans = zip(all, zip(starts, ends)).enumerated().map { i, one in
			Span(chapter: one.0, number: i + 1, share: byPage ? Double(one.1.1 - one.1.0) / pages : 1 / Double(all.count))
		}
	}
	/// As few rows as leave every chapter room for its name, all about as full.
	public func rows(_ width: Double) -> [[Span]] {
		guard !spans.isEmpty else { return [] }
		let fit = max(1, Int((width + Self.gap) / (Self.room + Self.gap)))
		let count = (spans.count + fit - 1) / fit
		let each = (spans.count + count - 1) / count
		return stride(from: 0, to: spans.count, by: each).map { Array(spans[$0..<min($0 + each, spans.count)]) }
	}
	/// How wide each chapter in a row is, together filling it.
	public static func widths(_ row: [Span], _ width: Double) -> [Double] {
		let spare = width - gap * Double(row.count - 1) - room * Double(row.count)
		let whole = row.reduce(0) { $0 + $1.share }
		return row.map { max(1, room + spare * $0.share / whole) }
	}
}

/// Everything you keep and every note you wrote, oldest first.
public struct Kept {
	public var things: [Entry] = []
	public var notes: [Entry] = []
	public init() {}
	public init(_ all: [Entry]) {
		things = all.filter { $0.parent_id == nil && ["book", "video", "problem", "note"].contains($0.kind) }.sorted { $0.created_at < $1.created_at }
		notes = all.filter(\.isSnippet).sorted { $0.created_at < $1.created_at }
	}
}

/// The same numbers for the same text every time, so nothing changes its looks.
public struct Steady {
	private var h: UInt32 = 2_166_136_261
	public init(_ text: String) { for c in text.unicodeScalars { h = (h ^ c.value) &* 16_777_619 } }
	public mutating func next() -> Double {
		h = (h ^ (h >> 15)) &* 2_246_822_507
		h = (h ^ (h >> 13)) &* 3_266_489_909
		h ^= h >> 16
		return Double(h) / 4_294_967_296
	}
}
