import MarginCore
import SwiftUI
import UniformTypeIdentifiers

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

struct HomeView: View {
	let title: String
	let topic: String?
	@ObservedObject private var store = Store.shared
	@State private var text = ""
	@State private var limit = 80
	@FocusState private var searching: Bool

	private var items: [Entry] {
		let here = store.entries.filter { topic == nil || $0.topic == topic }
		return text.isEmpty ? here.filter { $0.kind != "chapter" } : store.search(text, in: here)
	}
	var body: some View {
		let all = items
		ScrollView {
			VStack(alignment: .leading, spacing: 24) {
				VStack(spacing: 10) {
					TextField("Search", text: $text, prompt: Text(topic.map { "Search \($0)" } ?? "Search everything"))
						.textFieldStyle(.plain).font(Look.book(32, .regular)).focused($searching)
						.onExitCommand { text = "" }
					Rectangle().fill(searching ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary)).frame(height: 1)
				}
				Masonry {
					if text.isEmpty { Composer(parent: nil, topic: topic, prompt: "Add a thought, or paste a link").card() }
					ForEach(all.prefix(limit)) { e in
						if e.isSnippet { SnippetCard(e: e, showsOrigin: true) } else { EntryTile(e: e) }
					}
				}
				if all.isEmpty && !text.isEmpty { Text("Nothing matches “\(text)”.").foregroundStyle(.secondary) }
				if all.count > limit { Button("Show more") { limit += 80 }.frame(maxWidth: .infinity) }
			}
			.padding(.horizontal, 28).padding(.vertical, 20)
		}
		.background(Look.ground)
		.navigationTitle(title)
		.onChange(of: store.searching) { searching = true }
	}
}

struct ShelfView: View {
	let kind: Kind
	@ObservedObject private var store = Store.shared
	var body: some View {
		let all = store.pages(kind.id)
		let groups = Dictionary(grouping: all) { $0.topic ?? "No topic" }
		ScrollView {
			VStack(alignment: .leading, spacing: 28) {
				Text(kind.many).font(Look.book(32))
				ForEach(groups.keys.sorted { ($0 == "No topic" ? 1 : 0, $0) < ($1 == "No topic" ? 1 : 0, $1) }, id: \.self) { topic in
					VStack(alignment: .leading, spacing: 10) {
						Text(topic).font(.headline)
						LazyVGrid(columns: [GridItem(.adaptive(minimum: kind == .book ? 170 : 240), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
							ForEach(groups[topic] ?? []) { EntryTile(e: $0) }
						}
					}
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.horizontal, 28).padding(.vertical, 20)
		}
		.background(Look.ground)
		.overlay {
			if all.isEmpty {
				ContentUnavailableView {
					Label("No \(kind.many.lowercased()) yet", systemImage: kind.symbol)
				} description: {
					Text(hint)
				} actions: {
					Button("New \(kind.one.lowercased())") { store.creating = kind }.buttonStyle(MarkerButton())
				}
			}
		}
		.navigationTitle(kind.many)
	}
	private var hint: String {
		switch kind {
		case .book: "Add a book, then its chapters."
		case .video: "Paste a YouTube link to keep notes on it."
		case .problem: "Keep your first try, your thinking and the solution together."
		default: "A page can be about anything: an idea, a course, an article, a company."
		}
	}
}

struct Picture: View {
	let e: Entry
	var fill = false
	@State private var image: NSImage?
	@State private var failed = false
	var body: some View {
		Group {
			if let image {
				Image(nsImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
			} else {
				Rectangle().fill(Look.sunk).frame(height: 120)
					.overlay { if failed { Text("Picture not downloaded yet").font(.caption).foregroundStyle(.secondary) } }
			}
		}
		.accessibilityLabel(e.body.isEmpty ? (e.extra.isEmpty ? "Picture" : e.extra) : e.body)
		.task(id: e.files) {
			image = await Pictures.load(e)
			failed = image == nil
		}
	}
}

struct EntryTile: View {
	let e: Entry
	@ObservedObject private var store = Store.shared
	var body: some View {
		Button { store.open(e) } label: {
			VStack(alignment: .leading, spacing: 0) {
				if e.kind == "book" {
					Group {
						if e.file("media") != nil {
							Color.clear.overlay(alignment: .top) { Picture(e: e, fill: true) }
						} else if let cover = e.meta.cover {
							AsyncImage(url: URL(string: "https://covers.openlibrary.org/b/id/\(cover)-L.jpg")) {
								$0.resizable().aspectRatio(contentMode: .fill)
							} placeholder: {
								Look.sunk
							}
						} else {
							Text(e.title).font(Look.book(21)).foregroundStyle(Color(white: 0.95)).multilineTextAlignment(.leading)
								.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
								.background(Color(red: 0.173, green: 0.29, blue: 0.267))
						}
					}
					.aspectRatio(3 / 4, contentMode: .fit).clipped()
				}
				if e.kind == "video", let id = e.meta.youtube {
					AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")) {
						$0.resizable().aspectRatio(contentMode: .fill)
					} placeholder: {
						Look.sunk
					}
					.aspectRatio(16 / 9, contentMode: .fit).clipped()
				}
				VStack(alignment: .leading, spacing: 4) {
					Text(e.name).font(Look.book(16)).multilineTextAlignment(.leading)
					HStack(spacing: 5) {
						if store.page?.id == e.id { Image(systemName: "record.circle").foregroundStyle(.primary).accessibilityLabel("Capturing here") }
						Text(detail).lineLimit(1)
						if e.pending { PendingMark() }
					}
					.font(.system(size: 12)).foregroundStyle(.secondary)
				}
				.padding(14).frame(maxWidth: .infinity, alignment: .leading)
			}
			.card()
			.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.contextMenu {
			Button("Capture Here") { store.capture(to: e) }
			Button("Open on the Web") { NSWorkspace.shared.open(store.webURL(e.id)) }
		}
	}
	private var detail: String {
		let n = store.noteCount(e.id)
		return [e.meta.author ?? Kind.of(e.kind).one, e.topic, n > 0 ? (n == 1 ? "1 note" : "\(n) notes") : nil]
			.compactMap { $0 }.joined(separator: " · ")
	}
}

struct PendingMark: View {
	var body: some View {
		Image(systemName: "arrow.triangle.2.circlepath").help("Waiting to sync").accessibilityLabel("Waiting to sync")
	}
}

struct Composer: View {
	let parent: Entry?
	var topic: String?
	var prompt = "Write, or paste a link"
	var stage: String?
	var startsAsCode = false
	@ObservedObject private var store = Store.shared
	@State private var text = ""
	private var draft: String { "\(parent?.id ?? "-")/\(topic ?? "-")/\(stage ?? "-")" }
	@State private var code: Bool?
	@State private var choosing = false
	private var isCode: Bool { code ?? startsAsCode }
	private var page: Page? { parent.map { Page(id: $0.id, title: $0.name) } }
	private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			TextField(prompt, text: $text, axis: .vertical)
				.textFieldStyle(.plain).lineLimit(2...16)
				.font(isCode ? .system(size: 13, design: .monospaced) : .system(size: 14))
			HStack(spacing: 4) {
				Button("Code", systemImage: "chevron.left.forwardslash.chevron.right") { code = !isCode }
					.foregroundStyle(isCode ? Color.primary : .secondary).help(isCode ? "Write as text" : "Write as code")
					.accessibilityAddTraits(isCode ? .isSelected : [])
				if page != nil {
					Button("Screenshot", systemImage: "camera.viewfinder", action: shoot).help("Take a screenshot")
					Button("Picture", systemImage: "photo") { choosing = true }.help("Add a picture")
				}
				Spacer()
				if !words.isEmpty {
					Button("Save", action: save).buttonStyle(MarkerButton()).labelStyle(.titleOnly)
						.keyboardShortcut(.return, modifiers: .command).help("⌘ Return")
				}
			}
			.labelStyle(.iconOnly).buttonStyle(.borderless).frame(minHeight: 28)
		}
		.padding(14)
		.onAppear { if text.isEmpty { text = store.drafts[draft] ?? "" } }
		.onChange(of: text) { store.drafts[draft] = text.isEmpty ? nil : text }
		.fileImporter(isPresented: $choosing, allowedContentTypes: [.png, .jpeg, .heic, .tiff]) { result in
			guard let url = try? result.get() else { return }
			Composer.add(picture: url, to: page, stage: stage)
		}
	}
	static func add(picture url: URL, to page: Page?, stage: String? = nil) {
		let open = url.startAccessingSecurityScopedResource()
		defer { if open { url.stopAccessingSecurityScopedResource() } }
		guard let data = try? Data(contentsOf: url),
			let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
		else {
			Store.shared.problem = "That file isn't a picture Margin can read."
			return
		}
		Task { await Store.shared.save(Capture(kind: .image, text: "", page: page, stage: stage), image: png) }
	}
	private func shoot() {
		Task {
			guard let (png, source) = await Actions.picture() else { return }
			await store.save(Capture(kind: .image, text: "", page: page, source: source, stage: stage), image: png)
		}
	}
	private func save() {
		let words = words
		let raw = text
		text = ""
		Task {
			if !isCode, let link = Paste.link(words) {
				let url = link.absoluteString
				if parent == nil, Paste.youtube(url) != nil {
					store.open(await store.make(.video, title: "", topic: topic, url: url))
				} else if parent == nil, let name = Paste.leetcode(url) {
					store.open(await store.make(.problem, title: name, topic: topic ?? "DSA", url: url))
				} else {
					await store.save(Capture(kind: .link, text: link.host() ?? url, page: page, stage: stage, url: url))
				}
			} else {
				await store.save(
					Capture(
						kind: isCode ? .code : .text, text: isCode ? raw.trimmingCharacters(in: .newlines) : words, page: page,
						stage: stage))
			}
		}
	}
}
