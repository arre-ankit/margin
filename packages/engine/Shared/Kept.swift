import MarginCore
import SwiftUI

func count(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }

/// Colors that stay the same in the dark because they're things, not screens.
enum Paint {
	static func of(_ hex: UInt32) -> Color { Look.adaptive(hex, hex) }
	static let flag = Look.adaptive(0xF2C800, 0xFFE04A)
	static let paper = of(0xFBFAF4)
	static let ink = of(0x1B2422)
	static let spines: [(back: Color, text: Color)] = [
		(of(0x2C4A44), .white), (of(0xC8553D), .white), (of(0xE8B93B), ink), (of(0x1F55B8), .white), (of(0xE9E2D0), ink), (of(0x6B4A63), .white),
	]
}

/// Goes to a new line when a row is full.
struct Flow: Layout {
	var gap: CGFloat = 6
	private func place(_ width: CGFloat, _ views: Subviews) -> (points: [CGPoint], size: CGSize) {
		var at = CGPoint.zero
		var (row, right): (CGFloat, CGFloat) = (0, 0)
		let points = views.map { view in
			let size = view.sizeThatFits(.unspecified)
			if at.x > 0 && at.x + size.width > width {
				at = CGPoint(x: 0, y: at.y + row + gap)
				row = 0
			}
			defer {
				at.x += size.width + gap
				row = max(row, size.height)
				right = max(right, at.x - gap)
			}
			return at
		}
		return (points, CGSize(width: right, height: at.y + row))
	}
	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).size }
	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		for (view, p) in zip(subviews, place(bounds.width, subviews).points) { view.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
	}
}

/// One flag for each note.
struct Flags: View {
	/// The most flags a cover has room for.
	static let most = 44
	let id: String
	let n: Int
	var body: some View {
		Canvas { g, _ in
			var r = Steady(id + "f")
			for i in 0..<min(n, Self.most) {
				let (h, y) = (6 + r.next() * 6, r.next() * 4)
				g.fill(Path(CGRect(x: Double(i) * 3, y: y, width: 2, height: h)), with: .color(Paint.flag))
			}
		}
		.frame(width: CGFloat(min(n, Self.most)) * 3, height: 16).accessibilityHidden(true)
	}
}

/// Yellow is what you highlighted, blue is what you wrote.
struct Penned: View {
	let e: Entry
	@Environment(\.colorScheme) private var scheme
	var body: some View {
		let result = Words.results.first { $0.id == e.meta.result }?.label
		let text = e.plain.isEmpty ? result ?? e.name : e.plain
		var words = AttributedString(text.count > 170 ? text.prefix(170).trimmingCharacters(in: .whitespaces) + "…" : text)
		if e.isOwn { words.foregroundColor = Look.pen } else if scheme == .dark { words.foregroundColor = Look.marker } else { words.backgroundColor = Look.marker.opacity(0.7) }
		return Text(words).font(Look.book(20, .regular)).lineSpacing(3.2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
	}
}

/// A note as a line of your notebook.
struct NoteLine: View {
	let e: Entry
	let open: (Entry) -> Void
	var body: some View {
		let origin = Store.shared.origin(e)
		Button { open(e) } label: {
			VStack(alignment: .leading, spacing: 8) {
				if e.meta.type == "code" {
					Text(e.body.split(separator: "\n", omittingEmptySubsequences: false).prefix(7).joined(separator: "\n"))
						.font(.system(size: 13, design: .monospaced)).lineSpacing(4).lineLimit(7).multilineTextAlignment(.leading)
						.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Look.sunk, in: RoundedRectangle(cornerRadius: 8))
				} else if let strokes = e.meta.strokes, !strokes.isEmpty {
					InkView(strokes: strokes).frame(maxHeight: 240)
				} else if e.meta.type == "image" || e.meta.type == "drawing" {
					Picture(e: e).frame(maxHeight: 240, alignment: .leading).clipShape(RoundedRectangle(cornerRadius: 8))
				} else {
					Penned(e: e)
				}
				Text(origin.isEmpty ? e.topic ?? "" : origin).font(.footnote).foregroundStyle(.secondary)
					.multilineTextAlignment(.leading)
			}
			.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}

/// A book's own cover: from its PDF, from Open Library, or typed. `small` puts the picture on the typed one.
struct BookCover: View {
	let e: Entry
	var small = false
	@State private var arrived = false
	var body: some View {
		let shape = UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 9, topTrailingRadius: 9)
		// Typed, until the picture arrives, or for good when there isn't one.
		Paint.spines[0].back
			.overlay(alignment: .bottomLeading) {
				Text(e.title).font(Look.book(small ? 17 : 19)).foregroundStyle(.white.opacity(0.95)).multilineTextAlignment(.leading).minimumScaleFactor(0.45).padding(.vertical, 12).padding(.leading, 16)
					.padding(.trailing, 8)
					// The picture already says the title.
					.opacity(small && (arrived || e.file("media") != nil) ? 0 : 1)
			}
			.overlay(alignment: .topLeading) {
				if small {
					GeometryReader { room in
						let w = room.size.width * 0.66
						Color.clear.overlay(alignment: .top) { picture }.frame(width: w, height: w * 1.5)
							.clipShape(UnevenRoundedRectangle(topLeadingRadius: 1, bottomLeadingRadius: 1, bottomTrailingRadius: 3, topTrailingRadius: 3))
							.shadow(color: .black.opacity(0.35), radius: 5, y: 3)
							.position(x: room.size.width / 2 + 3.5, y: room.size.height / 2)
					}
				} else {
					Color.clear.overlay(alignment: .top) { picture }
				}
			}
			.overlay(alignment: .leading) { Color.black.opacity(0.14).frame(width: 7) }
			.aspectRatio(3 / 4, contentMode: .fit).clipShape(shape)
			.accessibilityHidden(true)
	}
	@ViewBuilder private var picture: some View {
		if e.file("media") != nil {
			Picture(e: e, fill: true)
		} else if let cover = e.meta.cover {
			AsyncImage(url: URL(string: "https://covers.openlibrary.org/b/id/\(cover)-L.jpg")) { $0.resizable().aspectRatio(contentMode: .fill).onAppear { arrived = true } } placeholder: { Color.clear }
		}
	}
}

/// A tiny copy of a page: its name, then a mark for each note on it.
struct MiniPage: View {
	let e: Entry
	var body: some View {
		let notes = Array(Store.shared.snippets(e.id).reversed().prefix(8))
		Canvas { g, size in
			g.scaleBy(x: size.width / 150, y: size.width / 150)
			func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: Color) { g.fill(Path(CGRect(x: x, y: y, width: w, height: h)), with: .color(c)) }
			let pen = Paint.of(0x1F55B8)
			bar(16, 18, min(118, 20 + Double(e.name.count) * 5), 8, Paint.ink)
			var r = Steady(e.id + "m")
			var y = 44.0
			for n in notes where y <= 178 {
				let type = n.meta.type
				if ["image", "drawing", "ink", "artifact"].contains(type) {
					let h = min(44, 190 - y)
					g.stroke(Path(CGRect(x: 17, y: y, width: 116, height: h)), with: .color(Paint.of(0xCFCAB9)), lineWidth: 1.5)
					var line = Path()
					line.move(to: CGPoint(x: 28, y: y + h * 0.72))
					line.addCurve(to: CGPoint(x: 120, y: y + h * 0.3), control1: CGPoint(x: 55, y: y - h * 0.1), control2: CGPoint(x: 80, y: y + h))
					g.stroke(line, with: .color(pen), style: StrokeStyle(lineWidth: 2, lineCap: .round))
					y += h + 11
					continue
				}
				let rows = max(1, min(5, Int((Double(min(400, n.body.count + n.extra.count)) / 34).rounded(.up))))
				for k in 0..<rows where y < 190 {
					let w = k == rows - 1 ? 34 + r.next() * 54 : 104 + r.next() * 12
					if type == "quote" {
						bar(15, y - 3, w + 2, 8, Paint.of(0xFFE887))
						bar(16, y, w, 2, Paint.of(0x8C8870))
					} else if type == "code" {
						bar(16 + Double(k % 3) * 8, y, w * 0.6, 2.4, Paint.of(0x6F7A76))
					} else {
						bar(16, y, w, 2.4, pen)
					}
					y += 10
				}
				y += 9
			}
		}
		.aspectRatio(3 / 4, contentMode: .fit).background(Paint.paper).compositingGroup().shadow(color: .black.opacity(0.16), radius: 9, y: 6).accessibilityHidden(true)
	}
}

/// A page as a small sheet of paper, or a book with a flag for each of its notes.
struct KeptTile: View {
	let e: Entry
	let open: (Entry) -> Void
	@ObservedObject private var store = Store.shared
	@State private var over = false
	var body: some View {
		let n = store.noteCount(e.id)
		Button { open(e) } label: {
			VStack(alignment: .leading, spacing: 0) {
				Group {
					if e.kind == "book" {
						BookCover(e: e, small: true).background(alignment: .topLeading) { Flags(id: e.id, n: n).offset(x: 14, y: -10) }.padding(.top, 10)
					} else {
						MiniPage(e: e)
					}
				}
				.offset(y: over ? -8 : 0).animation(.spring(duration: 0.3), value: over)
				Text(e.name).font(Look.book(17)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.top, 14).padding(.bottom, 4)
				Group {
					if let author = e.meta.author, !author.isEmpty { Text(author) }
					HStack(spacing: 5) {
						if n > 0 { Text(count(n, "note")) }
						if store.page?.id == e.id { Image(systemName: "record.circle").accessibilityLabel("Capturing here") }
						if e.pending { PendingMark() }
					}
				}
				.font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
			}
			.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
		}
		.buttonStyle(.plain).onHover { over = $0 }
		.contextMenu {
			Button("Capture here", systemImage: "record.circle") { store.capture(to: e) }
			Button("Open on the website", systemImage: "safari") { Device.open(store.webURL(e.id)) }
		}
	}
}

/// Up means you needed less help.
struct Steps: View {
	let tries: [Entry]
	var body: some View {
		// Results go from the best to the worst in words.json.
		let levels = tries.sorted { $0.created_at < $1.created_at }.compactMap { t in Words.results.firstIndex { $0.id == t.meta.result } }.suffix(6)
		Canvas { g, _ in
			g.fill(Path(CGRect(x: 0, y: 37, width: 90, height: 1)), with: .style(.quaternary))
			let w = 90 / Double(max(3, levels.count))
			var line = Path()
			for (i, level) in levels.enumerated() {
				let y = 5 + Double(level) * 14
				if i == 0 { line.move(to: CGPoint(x: 0, y: y)) } else { line.addLine(to: CGPoint(x: Double(i) * w, y: y)) }
				line.addLine(to: CGPoint(x: Double(i + 1) * w, y: y))
			}
			g.stroke(line, with: .color(Look.pen), lineWidth: 3)
		}
		.frame(width: 90, height: 40)
		.accessibilityLabel(levels.isEmpty ? Words.notTried : levels.map { Words.results[$0].label }.joined(separator: ", "))
	}
}

struct ProblemRow: View {
	let e: Entry
	let wide: Bool
	let open: (Entry) -> Void
	@ObservedObject private var store = Store.shared
	var body: some View {
		let due = store.isDue(e)
		Button { open(e) } label: {
			VStack(spacing: 0) {
				Divider()
				Group {
					if wide {
						HStack(spacing: 28) {
							name.frame(maxWidth: .infinity, alignment: .leading)
							Steps(tries: store.tries(e))
							again(due).frame(width: 130, alignment: .trailing)
						}
					} else {
						VStack(alignment: .leading, spacing: 4) {
							HStack(spacing: 16) {
								name.frame(maxWidth: .infinity, alignment: .leading)
								Steps(tries: store.tries(e))
							}
							again(due).frame(maxWidth: .infinity, alignment: .trailing)
						}
					}
				}
				.padding(.vertical, 13)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.contextMenu { Button("Capture here", systemImage: "record.circle") { store.capture(to: e) } }
	}
	private var name: some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(e.name).font(Look.book(19)).multilineTextAlignment(.leading)
			HStack(spacing: 5) {
				if let hard = e.meta.difficulty { Text(hard) }
				if store.page?.id == e.id { Image(systemName: "record.circle").accessibilityLabel("Capturing here") }
				if e.pending { PendingMark() }
			}
			.font(.footnote).foregroundStyle(.secondary)
		}
	}
	private func again(_ due: Bool) -> some View {
		Text(e.againText).font(.footnote.weight(due ? .semibold : .regular)).foregroundStyle(due ? .primary : .secondary).multilineTextAlignment(.trailing)
	}
}

/// The topics of a page or a book, and the place to change them.
struct TopicTags: View {
	let e: Entry
	let openTopic: (String) -> Void
	@ObservedObject private var store = Store.shared
	@State private var choosing = false
	@State private var text = ""
	@FocusState private var typing: Bool
	private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
	var body: some View {
		let mine = e.topics
		VStack(alignment: .leading, spacing: 10) {
			Flow {
				ForEach(mine, id: \.self) { t in tag(t, on: false) { openTopic(t) } }
				Button(choosing ? Words.done : mine.isEmpty ? Words.addTopic : Words.changeTopics) { withAnimation { choosing.toggle() } }
					.buttonStyle(.plain).font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 7).disabled(e.pending)
			}
			if choosing {
				let names = store.topics + mine.filter { !store.topics.contains($0) }
				let shown = names.filter { typed.isEmpty || $0.localizedCaseInsensitiveContains(typed) }
				let same = names.first { $0.caseInsensitiveCompare(typed) == .orderedSame }
				TextField(Words.findTopic, text: $text).textFieldStyle(.plain).focused($typing).padding(10).frame(maxWidth: 320)
					.background(Look.card, in: RoundedRectangle(cornerRadius: 8))
					.onSubmit { if !typed.isEmpty { flip(same ?? shown.first ?? typed) } }
				Flow {
					ForEach(shown, id: \.self) { t in tag(t, on: mine.contains(t)) { flip(t) } }
					if !typed.isEmpty && same == nil { tag("Make “\(typed)”", on: false) { flip(typed) } }
				}
			}
		}
	}
	private func tag(_ name: String, on: Bool, _ act: @escaping () -> Void) -> some View {
		Button(action: act) {
			Text(name).font(.subheadline.weight(.medium)).lineLimit(1).foregroundStyle(on ? Look.onMarker : .primary).padding(.horizontal, 11).padding(.vertical, 7)
				.background(on ? Look.marker : Look.card, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
		}
		.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
	}
	private func flip(_ name: String) {
		let new = e.topics.contains(name) ? e.topics.filter { $0 != name } : e.topics + [name]
		text = ""
		Task { await store.edit(e, ["topic": new.first ?? "", "meta": ["topics": Array(new.dropFirst())]]) }
	}
}

/// The book seen from its page edge. Each stretch is a chapter, and opens it.
struct BookEdge: View {
	let book: Entry
	let open: (Entry) -> Void
	@ObservedObject private var store = Store.shared
	@Environment(\.accessibilityReduceMotion) private var calm
	/// The chapter under the pointer, or under your finger as it slides.
	@State private var over: String?
	@State private var width: CGFloat = 1
	private let rise: CGFloat = 14

	var body: some View {
		let edge = PageEdge(chapters: store.chapters(book.id))
		if let first = edge.spans.first, edge.spans.count > 1 {
			let picked = edge.spans.first { $0.chapter.id == over } ?? first
			let rows = edge.rows(width)
			VStack(alignment: .leading, spacing: 10) {
				ForEach(rows, id: \.first!.chapter.id) { row($0, picked.number, rows.count == 1 ? 170 : width < 500 ? 72 : 96) }
				card(picked.chapter, picked.number).frame(minHeight: 72, alignment: .topLeading).padding(.top, 10).accessibilityHidden(true)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
		}
	}
	private func row(_ row: [PageEdge.Span], _ picked: Int, _ height: CGFloat) -> some View {
		let widths = PageEdge.widths(row, width)
		return HStack(alignment: .top, spacing: PageEdge.gap) {
			ForEach(Array(zip(row, widths)), id: \.0.chapter.id) { s, w in
				Button { open(s.chapter) } label: { stretch(s, w, height, s.number == picked) }
					.buttonStyle(.plain).onHover { if $0 { over = s.chapter.id } }
					.accessibilityLabel(s.chapter.name)
			}
		}
		.animation(calm ? nil : .spring(duration: 0.3), value: picked)
		.onSlide { x in
			var end = 0.0
			for (s, w) in zip(row, widths) {
				end += w + PageEdge.gap
				if x < end || s.number == row.last?.number {
					over = s.chapter.id
					break
				}
			}
		}
	}
	private func stretch(_ s: PageEdge.Span, _ w: CGFloat, _ height: CGFloat, _ on: Bool) -> some View {
		VStack(alignment: .leading, spacing: 1) {
			Canvas { g, size in
				g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Look.adaptive(0xF3EAD2, 0xEFE9DA)))
				var lines = Path()
				for x in stride(from: 1.4, to: size.width, by: 2) { lines.addRect(CGRect(x: x, y: 0, width: 0.6, height: size.height)) }
				g.fill(lines, with: .color(Look.adaptive(0xB3A582, 0xCFC7B3)))
			}
			.frame(height: height + (on ? rise : 0)).frame(height: height + rise, alignment: .bottom).padding(.bottom, 9)
			Text("\(s.number)").fontWeight(.semibold)
			Text(s.chapter.name).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
		}
		.font(.system(size: 12)).foregroundStyle(on ? .primary : .secondary)
		.frame(width: w, alignment: .leading).contentShape(Rectangle())
	}
	private func card(_ chapter: Entry, _ number: Int) -> some View {
		let row = width < 500 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 24))
		return Button { open(chapter) } label: {
			row {
				Text("Chapter \(number)").font(Look.book(21, .regular)).frame(width: width < 500 ? nil : 120, alignment: .leading)
				Text(chapter.name).font(Look.book(width < 500 ? 23 : 28, .light)).multilineTextAlignment(.leading).frame(maxWidth: 560, alignment: .leading)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}

/// Columns that fill from the shortest, like the wall on the website.
struct Masonry: Layout {
	var gap: CGFloat = 14
	var ideal: CGFloat = 280
	private func place(_ width: CGFloat, _ views: Subviews) -> (frames: [CGRect], height: CGFloat) {
		let n = max(1, Int((width + gap) / (ideal + gap)))
		let w = (width - gap * CGFloat(n - 1)) / CGFloat(n)
		var bottoms = [CGFloat](repeating: 0, count: n)
		let frames = views.map { view in
			let height = view.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
			let c = bottoms.indices.min { bottoms[$0] < bottoms[$1] - 1 }!
			defer { bottoms[c] += height + gap }
			return CGRect(x: CGFloat(c) * (w + gap), y: bottoms[c], width: w, height: height)
		}
		return (frames, max(0, (bottoms.max() ?? 0) - gap))
	}
	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let width = proposal.width ?? 900
		return CGSize(width: width, height: place(width, subviews).height)
	}
	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		for (view, f) in zip(subviews, place(bounds.width, subviews).frames) {
			view.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
		}
	}
}

extension View {
	/// Follows a pointer or finger as it slides sideways. On a phone, sliding up and down still scrolls the page.
	func onSlide(_ moved: @escaping (CGFloat) -> Void) -> some View {
		#if os(macOS)
			simultaneousGesture(DragGesture(minimumDistance: 3).onChanged { moved($0.location.x) })
		#else
			gesture(SidewaysPan(moved: moved))
		#endif
	}
}

#if os(iOS)
	private struct SidewaysPan: UIGestureRecognizerRepresentable {
		let moved: (CGFloat) -> Void
		final class Judge: NSObject, UIGestureRecognizerDelegate {
			func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
				guard let v = (g as? UIPanGestureRecognizer)?.velocity(in: g.view) else { return true }
				return abs(v.x) > abs(v.y)
			}
		}
		func makeCoordinator(converter: CoordinateSpaceConverter) -> Judge { Judge() }
		func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
			let pan = UIPanGestureRecognizer()
			pan.maximumNumberOfTouches = 1
			pan.delegate = context.coordinator
			return pan
		}
		func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
			if pan.state == .began || pan.state == .changed { moved(context.converter.localLocation.x) }
		}
	}
#endif
