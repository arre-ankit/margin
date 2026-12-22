import MarginCore
import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
	let title: String
	let topic: String?
	@ObservedObject private var store = Store.shared
	@State private var text = ""
	@State private var limit = 80
	@FocusState private var searching: Bool

	private var items: [Entry] {
		let here = store.entries.filter { $0.isAbout(topic) }
		return text.isEmpty ? here.filter { $0.kind != "chapter" && !$0.isBareTry } : store.search(text, in: here)
	}
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 24) {
				VStack(spacing: 10) {
					TextField("Search", text: $text, prompt: Text(topic.map { "Search \($0)" } ?? Words.searchEverything))
						.textFieldStyle(.plain).font(Look.book(32, .regular)).focused($searching)
						.onExitCommand { text = "" }
					Rectangle().fill(searching ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary)).frame(height: 1)
				}
				if let topic, text.isEmpty { about(topic) } else { wall }
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.horizontal, 28).padding(.vertical, 20)
		}
		.background(Look.ground)
		.navigationTitle(title)
		.onChange(of: store.searching) { searching = true }
	}
	@ViewBuilder private func about(_ topic: String) -> some View {
		let groups = store.about(topic)
		if groups.isEmpty { Text(Words.nothingAbout).foregroundStyle(.secondary) }
		ForEach(groups, id: \.kind) { kind, items in
			VStack(alignment: .leading, spacing: 10) {
				Text(kind.many).font(.headline)
				Things(kind: kind, items: items)
			}
		}
	}
	@ViewBuilder private var wall: some View {
		let all = items
		if topic == nil { AlsoInFinds(text: text) }
		Masonry {
			if text.isEmpty { Composer(parent: nil, topic: topic, prompt: Words.writeNote).card() }
			ForEach(all.prefix(limit)) { e in
				if e.isSnippet { SnippetCard(e: e, showsOrigin: true) } else { EntryTile(e: e) }
			}
		}
		if all.isEmpty && !text.isEmpty { Text("Nothing matches “\(text)”.").foregroundStyle(.secondary) }
		if all.count > limit { Button(Words.showMore) { limit += 80 }.frame(maxWidth: .infinity) }
	}
}

struct ShelfView: View {
	let kind: Kind
	@ObservedObject private var store = Store.shared
	@State private var only = ""
	var body: some View {
		let all = store.pages(kind.id)
		let groups = Dictionary(grouping: all.filter { store.fits($0, only) }) { $0.topic ?? Words.noTopic }
		ScrollView {
			VStack(alignment: .leading, spacing: 28) {
				Text(kind.many).font(Look.book(32))
				if kind == .video && !all.isEmpty { WatchFilter(only: $only).fixedSize() }
				if kind == .problem && !all.isEmpty { ProblemFilter(only: $only).fixedSize() }
				ForEach(groups.keys.sorted { ($0 == Words.noTopic ? 1 : 0, $0) < ($1 == Words.noTopic ? 1 : 0, $1) }, id: \.self) { topic in
					VStack(alignment: .leading, spacing: 10) {
						Text(topic).font(.headline)
						Things(kind: kind, items: groups[topic] ?? [])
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
					Text(kind.empty)
				} actions: {
					Button("\(Words.new) \(kind.one.lowercased())") { store.creating = kind }.buttonStyle(MarkerButton())
				}
			}
		}
		.navigationTitle(kind.many)
	}
}

/// Things of one kind, the way their own screen shows them.
struct Things: View {
	let kind: Kind
	let items: [Entry]
	private let store = Store.shared
	var body: some View {
		if kind == .problem {
			VStack(spacing: 0) { ForEach(items) { ProblemRow(e: $0, wide: true, open: store.open) } }
		} else if kind == .video {
			LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
				ForEach(items) { EntryTile(e: $0) }
			}
		} else {
			LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 32, alignment: .top)], alignment: .leading, spacing: 32) {
				ForEach(items) { KeptTile(e: $0, open: store.open) }
			}
			.padding(.top, 6)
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
					BookCover(e: e)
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
						Text(e.detail).lineLimit(2).multilineTextAlignment(.leading)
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
			Button("Capture here") { store.capture(to: e) }
			Button("Open on the website") { NSWorkspace.shared.open(store.webURL(e.id)) }
		}
	}
}

struct Composer: View {
	let parent: Entry?
	var topic: String?
	var prompt = Words.writeNote
	var stage: String?
	var startsAsCode = false
	/// The video this page is about, so notes keep the time.
	var playback: Playback?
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
				Button(Words.code, systemImage: "chevron.left.forwardslash.chevron.right") { code = !isCode }
					.foregroundStyle(isCode ? Color.primary : .secondary).help(isCode ? "Write as text" : "Write as code")
					.accessibilityAddTraits(isCode ? .isSelected : [])
				if page != nil {
					Button(Words.screenshot, systemImage: "camera.viewfinder", action: shoot).help("Take a screenshot")
					Button(Words.picture, systemImage: "photo") { choosing = true }.help("Add a picture")
				}
				Spacer()
				if !words.isEmpty {
					Button(Words.save, action: save).buttonStyle(MarkerButton()).labelStyle(.titleOnly)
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
			Composer.add(picture: url, to: page, stage: stage, t: playback?.stamp)
		}
	}
	static func add(picture url: URL, to page: Page?, stage: String? = nil, t: Double? = nil) {
		let open = url.startAccessingSecurityScopedResource()
		defer { if open { url.stopAccessingSecurityScopedResource() } }
		guard let data = try? Data(contentsOf: url),
			let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
		else {
			Store.shared.problem = "That file isn't a picture Margin can read."
			return
		}
		var capture = Capture(kind: .image, text: "", page: page, stage: stage)
		capture.t = t
		Task { [capture] in await Store.shared.save(capture, image: png) }
	}
	private func shoot() {
		let t = playback?.stamp
		Task {
			guard let (png, source) = await Actions.picture() else { return }
			var capture = Capture(kind: .image, text: "", page: page, source: source, stage: stage)
			capture.t = t
			await store.save(capture, image: png)
		}
	}
	private func save() {
		let words = words
		let raw = text
		let t = playback?.stamp
		text = ""
		Task {
			if !isCode, let link = Paste.link(words) {
				let url = link.absoluteString
				if parent == nil, Paste.youtube(url) != nil {
					store.open(await store.make(.video, title: "", topic: topic, url: url))
				} else if parent == nil, Paste.leetcode(url) != nil {
					store.open(await store.make(.problem, title: "", topic: topic, url: url))
				} else {
					var capture = Capture(kind: .link, text: link.host() ?? url, page: page, stage: stage, url: url)
					capture.t = t
					await store.save(capture)
				}
			} else {
				var capture = Capture(
					kind: isCode ? .code : .text, text: isCode ? raw.trimmingCharacters(in: .newlines) : words, page: page, stage: stage)
				capture.t = t
				await store.save(capture)
			}
		}
	}
}
