import MarginCore
import SwiftUI

/// The same colors as the website, so the two read as one thing.
enum Look {
	static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
		func part(_ hex: UInt32, _ shift: UInt32) -> CGFloat { CGFloat(hex >> shift & 255) / 255 }
		#if os(macOS)
			return Color(
				nsColor: NSColor(name: nil) { appearance in
					let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
					return NSColor(srgbRed: part(hex, 16), green: part(hex, 8), blue: part(hex, 0), alpha: 1)
				})
		#else
			return Color(
				uiColor: UIColor { traits in
					let hex = traits.userInterfaceStyle == .dark ? dark : light
					return UIColor(red: part(hex, 16), green: part(hex, 8), blue: part(hex, 0), alpha: 1)
				})
		#endif
	}
	static let ground = adaptive(0xE9EDEB, 0x161B1A)
	static let card = adaptive(0xFFFFFF, 0x212827)
	static let sunk = adaptive(0xDDE3E0, 0x0F1312)
	/// Your own words, as if written in pen.
	static let pen = adaptive(0x1F55B8, 0xA3C1FF)
	static let marker = Color(red: 1, green: 0.878, blue: 0.29)
	static let onMarker = Color(red: 0.106, green: 0.141, blue: 0.133)

	static func book(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
		.system(size: size, weight: weight, design: .serif)
	}
}

struct Kind: Identifiable, Hashable {
	let id: String
	let one: String
	let many: String
	let symbol: String
	static let page = named("note", "doc.text")
	static let book = named("book", "book.closed")
	static let video = named("video", "play.rectangle")
	static let problem = named("problem", "curlybraces")
	static let chapter = named("chapter", "bookmark")
	static let note = named("snippet", "text.quote")
	static let find = named("find", "bookmark.fill")
	private static func named(_ id: String, _ symbol: String) -> Kind {
		Kind(id: id, one: Words.kinds[id]!.one, many: Words.kinds[id]!.many, symbol: symbol)
	}
	var empty: String { Words.kinds[id]!.empty }
	/// What you can start on its own. Chapters are added inside a book.
	static let all = [page, book, video, problem]
	static func of(_ id: String) -> Kind { (all + [chapter, note, find]).first { $0.id == id } ?? page }
}

struct MarkerButton: ButtonStyle {
	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.font(.system(size: 13, weight: .semibold))
			.foregroundStyle(Look.onMarker)
			.padding(.horizontal, 14).padding(.vertical, 7)
			.background(Look.marker.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
	}
}

extension View {
	func card() -> some View { background(Look.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous)) }
}

func clock(_ t: Double) -> String {
	let s = Int(t)
	return s >= 3600
		? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
