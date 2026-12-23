import Foundation

/// Which notes can become one. The website has the same rule in merge.ts, and its server does the joining.
public enum Merge {
	/// A picture, a drawing, a link or an artifact. One note has room for one of these.
	private static func isThing(_ e: Entry) -> Bool { !["text", "quote", "code"].contains(e.meta.type ?? "text") }
	/// Handwriting belongs to its place in a PDF, every try at a problem counts by itself, and Margin has to have both notes.
	private static func alone(_ e: Entry) -> Bool { !e.isSnippet || e.pending || e.meta.type == "ink" || e.meta.result != nil }
	public static func can(_ a: Entry, _ b: Entry) -> Bool {
		a.id != b.id && a.parent_id == b.parent_id && !alone(a) && !alone(b) && !(isThing(a) && isThing(b))
	}
	/// A page's notes from top to bottom. Notes follow the book or the video. Anything without a place goes after, in the order it was added.
	public static func inOrder(_ notes: [Entry], _ kind: String, stages: [String] = []) -> [Entry] {
		func place(_ n: Entry) -> Double {
			switch kind {
			case "video": n.meta.t ?? 0
			case "problem": Double(stages.firstIndex(of: n.meta.stage ?? "notes") ?? stages.count)
			default: n.meta.anchor.map { Double($0.page) } ?? .infinity
			}
		}
		return notes.sorted { (place($0), $0.created_at) < (place($1), $1.created_at) }
	}
}

extension Entry {
	/// The highlight as you'd change it: tables saved as plain text are easier to change once they look like tables.
	public var keptText: String? { meta.type == "quote" ? shape ?? extra : nil }
	/// What to send after changing a note's words.
	public func changes(kept: String, own: String) -> [String: Any] {
		var fields: [String: Any] = ["body": own]
		if let before = keptText, kept != before {
			fields["extra"] = kept
			if shape != nil { fields["meta"] = ["rich": true] }
		}
		return fields
	}
	public var allSources: [Source] { ([meta.source].compactMap { $0 } + (meta.sources ?? [])).filter { $0.title ?? $0.app ?? $0.url != nil } }
}
