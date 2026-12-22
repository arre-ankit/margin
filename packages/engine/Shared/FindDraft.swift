import MarginCore
import SwiftUI

/// A bookmark ribbon: straight at the top, notched at the bottom.
struct Ribbon: Shape {
	var notch: CGFloat = 0.42
	func path(in r: CGRect) -> Path {
		Path { p in
			p.move(to: r.origin)
			p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
			p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
			p.addLine(to: CGPoint(x: r.midX, y: r.maxY - min(r.width * notch, 9)))
			p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
			p.closeSubpath()
		}
	}
}

/// Why you kept a find, and the color of its ribbon.
struct FindType: Identifiable, Hashable {
	let id: String, one: String, many: String, color: Color
	static let all = Words.finds.map { FindType(id: $0.id, one: $0.one, many: $0.many, color: Look.adaptive($0.color, $0.color)) }
	static func of(_ id: String?) -> FindType { all.first { $0.id == id } ?? all.last! }
	/// Written on any ribbon.
	static let ink = Look.adaptive(0x17171A, 0x17171A)
}

/// The Finds side is a quiet room, so the only color comes from what you saved.
extension Look {
	static let gallery = adaptive(0xF7F7F8, 0x101012)
	static let plate = adaptive(0xFFFFFF, 0x1D1D20)
	static let well = adaptive(0xE9E9EC, 0x26262A)
	static func loud(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy) }
}

/// Something about to become a find.
struct FindDraft: Identifiable {
	enum Thing { case link(String), words(String), picture(Data), clip(URL) }
	let id = UUID()
	var thing: Thing?
	var source: Source?

	/// A lone address is a link, and so is the command that installs a skill.
	static func text(_ text: String) -> Thing? {
		let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
		if text.isEmpty { return nil }
		return (Paste.page(ofCommand: text) ?? Paste.link(text) ?? only(text)).map { .link($0.absoluteString) } ?? .words(text)
	}
	/// Apps like to add a few words around the address they share.
	private static func only(_ text: String) -> URL? {
		guard text.count < 400, let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
		let found = finder.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url).filter { $0.scheme?.hasPrefix("http") == true }
		return found.count == 1 ? found[0] : nil
	}
	/// The tab it belongs under, or nothing if the page has to be read first.
	static func type(_ thing: Thing?) -> String? {
		switch thing {
		case .link(let url): Paste.find(url)
		case .words(let words): Paste.isSkill(words) ? "skill" : "random"
		case .clip, .picture, nil: "inspiration"
		}
	}
	/// Puts it in the outbox. Recordings are made smaller first, which can take a moment.
	static func save(_ thing: Thing, type: String?, why: String, source: Source? = nil, to outbox: Outbox) async throws {
		func find(url: String? = nil, title: String = "", words: String = "", media: String? = nil, size: [Double]? = nil) -> Capture {
			var made = Capture.find(type, title: title, why: why, url: url, words: words, media: media, size: size)
			made.made?.meta.source = source
			return made
		}
		switch thing {
		case .link(let url): try await outbox.add(find(url: url))
		case .words(let words): try await outbox.add(find(title: Paste.isSkill(words) ? Paste.name(ofSkill: words) : "", words: words))
		case .picture(let data):
			let isPhoto = data.starts(with: [0xFF, 0xD8])
			try await outbox.add(find(media: isPhoto ? "image/jpeg" : "image/png", size: Clip.size(ofPicture: data)), image: data)
		case .clip(let file):
			if Clip.isGIF(file) {
				let size = (try? Data(contentsOf: file, options: .mappedIfSafe)).flatMap(Clip.size)
				return try await outbox.add(find(media: "image/gif", size: size), file: file)
			}
			guard let small = await Clip.prepare(file) else { throw APIError.refused("That recording can't be read.") }
			defer { try? FileManager.default.removeItem(at: small) }
			try await outbox.add(find(media: "video/mp4", size: await Clip.size(ofVideo: small)), file: small)
		}
	}
}

/// Pick a ribbon. Empty means nobody has yet.
struct FindTypes: View {
	@Binding var type: String
	var body: some View {
		ScrollView(.horizontal) {
			HStack(spacing: 1) {
				ForEach(FindType.all) { t in
					Button { type = t.id } label: {
						HStack(spacing: 5) {
							Ribbon().fill(t.color).frame(width: 9, height: 14)
							Text(t.one).font(.footnote.weight(.semibold))
						}
						.padding(.horizontal, 7.5).padding(.vertical, 8)
						.background(type == t.id ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: Capsule())
						.contentShape(Capsule())
					}
					.buttonStyle(.plain).accessibilityAddTraits(type == t.id ? .isSelected : [])
				}
			}
		}
		.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
	}
}
