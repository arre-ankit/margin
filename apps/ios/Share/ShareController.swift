import MarginCore
import SwiftUI
import UIKit

/// "Share → Margin" in any app. It writes to the same offline outbox as the app, so nothing is lost without a connection.
final class ShareController: UIViewController {
	override func viewDidLoad() {
		super.viewDidLoad()
		let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
		let view = ShareView(
			providers: items.flatMap { $0.attachments ?? [] },
			title: items.compactMap { $0.attributedTitle?.string ?? $0.attributedContentText?.string }.first { !$0.isEmpty && $0.count < 200 },
			words: items.compactMap { $0.attributedContentText?.string }.first { !$0.isEmpty },
			close: { [weak self] saved in
				if saved {
					self?.extensionContext?.completeRequest(returningItems: nil)
				} else {
					self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
				}
			})
		let host = UIHostingController(rootView: view)
		addChild(host)
		host.view.frame = self.view.bounds
		host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		self.view.addSubview(host.view)
		host.didMove(toParent: self)
	}
}

/// Things that get their own page, instead of a link on another one.
enum Shared {
	case video(String), problem(String)
	init?(_ text: String) {
		if let id = Paste.youtube(text) { self = .video(id) } else if let slug = Paste.leetcode(text) { self = .problem(slug) } else { return nil }
	}
	var kind: String { if case .video = self { "video" } else { "problem" } }
	func isAbout(_ e: Entry) -> Bool {
		switch self {
		case .video(let id): e.kind == "video" && e.meta.youtube == id
		case .problem(let slug): e.leetcode == slug
		}
	}
}

struct ShareView: View {
	let providers: [NSItemProvider]
	let title: String?
	let words: String?
	let close: (Bool) -> Void
	@State private var items: [Incoming]?
	@State private var page = Profile.load("page", Page.self)
	@State private var pages: [Page] = []
	@State private var own = ""
	@State private var busy = false
	@State private var trouble = ""
	@State private var shared: Shared?
	@State private var starts: Double?
	/// The new page this makes, once it has been looked up.
	@State private var made: Capture?
	@State private var looking = false
	/// The page this already has.
	@State private var known: Entry?
	@State private var library: [Entry] = []
	@State private var topics: [String] = []
	@State private var topic = ""
	/// Remembers the side you shared to last.
	@State private var toFinds = Profile.hasFinds && Profile.defaults.bool(forKey: "shareToFinds")
	@State private var ribbon = ""
	private var drafts: [FindDraft] { Incoming.finds(items ?? []) }
	/// A recording has no place in notes.
	private var onlyFinds: Bool { items?.contains { if case .clip(let file) = $0 { !Clip.isGIF(file) } else { false } } == true }

	var body: some View {
		NavigationStack {
			Form {
				if Profile.hasFinds && !onlyFinds {
					Section {
						Picker("Save to", selection: $toFinds) {
							Text(Words.notes).tag(false)
							Text(Kind.find.many).tag(true)
						}
						.pickerStyle(.segmented)
					}
					.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
				}
				Section { if !toFinds, let shared { card(shared) } else { preview } }
				if toFinds {
					Section { TextField(Words.whyLike, text: $own, axis: .vertical).lineLimit(2...6) }
					Section { FindTypes(type: $ribbon) } footer: { if ribbon.isEmpty { Text(Words.sorts) } }.listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
				} else { Section { TextField(shared != nil && known == nil ? Words.whySave : Words.ownWords, text: $own, axis: .vertical).lineLimit(2...6) } }
				if toFinds {} else if shared != nil {
					if known == nil {
						Section(Words.topic) {
							HStack {
								TextField("Optional", text: $topic)
								Menu("Topics", systemImage: "chevron.up.chevron.down") { ForEach(topics, id: \.self) { t in Button(t) { topic = t } } }.labelStyle(.iconOnly)
							}
						}
					}
				} else { Section {
					Picker("Save to", selection: $page) {
						Text(Words.everything).tag(Page?.none)
						ForEach(pages, id: \.id) { p in Text(p.book.map { "\(p.title) · \($0)" } ?? p.title).lineLimit(1).tag(Page?.some(p)) }
					}
					.pickerStyle(.navigationLink)
				} }
				if !trouble.isEmpty { Section { Text(trouble).foregroundStyle(.red) } }
			}
			.navigationTitle(Profile.name).navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { close(false) } }
				ToolbarItem(placement: .confirmationAction) {
					Button(Words.save, systemImage: "checkmark", action: save).disabled(busy || items?.isEmpty != false || (toFinds ? drafts.isEmpty : known != nil && mine.isEmpty))
				}
			}
		}
		.task {
			let saved = Snapshot.load(Profile.library, server: Profile.server.absoluteString)
			// Shared moments ago, and not sent yet.
			let queued = await (try? Outbox(folder: Profile.outbox))?.waiting() ?? []
			let known = Snapshot.merge(saved.entries, waiting: queued)
			library = known
			topics = saved.topics
			let names = Dictionary(known.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
			let all = known.filter { !$0.isSnippet }.map { Page(id: $0.id, title: $0.name, book: $0.parent_id.flatMap { names[$0] }) }
			let first = [page].compactMap { $0 } + (Profile.load("recent", [Page].self) ?? [])
			var seen: Set<String> = []
			pages = (first + all).filter { seen.insert($0.id).inserted }
			if let page { self.page = pages.first { $0.id == page.id } }
			let read = await Incoming.read(providers, title: title, words: words, clips: Profile.hasFinds)
			if read.isEmpty && !Profile.hasFinds { trouble = "Notes can’t hold this yet." }
			ribbon = FindDraft.type(Incoming.finds(read).first?.thing) ?? ""
			let link = read.lazy.compactMap { item -> String? in
				switch item {
				case .link(let url, _): url.absoluteString
				// Apps like YouTube may send the address among other words.
				case .words(let text, _): text.count < 400 ? text : nil
				case .picture, .clip: nil
				}
			}.first { Shared($0) != nil }
			if let link, let found = Shared(link) {
				shared = found
				starts = Paste.start(link)
				self.known = library.first(where: found.isAbout)
				items = read
				if self.known == nil { await look(found) }
			} else {
				items = read
			}
			if onlyFinds { toFinds = true }
		}
	}
	/// Some apps give the address again instead of a title.
	private var given: String? { title.flatMap { $0.contains("://") ? nil : $0 } }
	private var mine: String { own.trimmingCharacters(in: .whitespacesAndNewlines) }
	private func look(_ it: Shared) async {
		looking = true
		let api = API(base: Profile.server, passcode: { Passcode.read() })
		// It may have been saved from another device, or from here just before, since the app last synced.
		async let shelf = try? api.shelf(it.kind)
		defer { looking = false }
		switch it {
		case .video(let id):
			let details = await api.video(id)
			made = .video(id, title: details == nil ? given : nil, details: details)
			if topic.isEmpty, let details { topic = Videos.topic(title: details.title, author: details.author, in: library, topics: topics) ?? "" }
		case .problem(let slug):
			made = .problem(slug, details: await api.problem(slug))
			if topic.isEmpty { topic = made?.made?.topic ?? "" }
		}
		if let there = await shelf?.first(where: it.isAbout) { known = there }
	}
	private func card(_ it: Shared) -> some View {
		let e = known ?? made?.made
		let chapters = e?.meta.chapters?.count ?? 0
		let about = [
			e?.meta.author, e?.meta.length.map(clock), chapters > 0 ? "\(chapters) chapters" : nil, e?.meta.number, e?.meta.difficulty,
		].compactMap { $0 }
		return HStack(alignment: .top, spacing: 14) {
			if case .video(let id) = it {
				AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: { Look.sunk }
					.frame(width: 120, height: 68).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
			}
			VStack(alignment: .leading, spacing: 4) {
				Text(e?.name ?? (looking ? Words.searching : given ?? "")).font(Look.book(17)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
				if !about.isEmpty { Text(about.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary) }
				if known != nil { Label("\(Words.alreadySaved). Add a note to it.", systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.secondary) }
			}
		}
	}
	@ViewBuilder private var preview: some View {
		if let items {
			if items.isEmpty { Text("There's nothing here Margin can save.").foregroundStyle(.secondary) }
			ForEach(Array(items.enumerated()), id: \.offset) { _, item in
				switch item {
				case .words(let text, _): Text(text).font(Look.book(17, .regular)).lineLimit(8)
				case .link(let url, let title):
					VStack(alignment: .leading) {
						if let title { Text(title).lineLimit(2) }
						Text(url.absoluteString).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
					}
				case .clip(let file): Still(file: file)
				case .picture(let data): if let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220) }
				}
			}
		} else {
			ProgressView().frame(maxWidth: .infinity)
		}
	}
	private func save() {
		guard let items, !busy else { return }
		busy = true
		Task {
			do {
				let outbox = try Outbox(folder: Profile.outbox)
				if !onlyFinds { Profile.defaults.set(toFinds, forKey: "shareToFinds") }
				if toFinds {
					let all = drafts
					for draft in all { if let thing = draft.thing { try await FindDraft.save(thing, type: all.count == 1 ? (ribbon.isEmpty ? nil : ribbon) : FindDraft.type(thing), why: mine, source: draft.source, to: outbox) } }
				} else if let shared {
					// Saved right away: give the lookup a moment, so this can't become a second page.
					for _ in 0..<40 where looking { try? await Task.sleep(for: .milliseconds(100)) }
					var target = known.map { Page(id: $0.id, title: $0.name) }
					if target == nil {
						// Saved before the lookup finished: Margin fills the details in later.
						var new: Capture = made ?? { switch shared { case .video(let id): .video(id, title: given, details: nil); case .problem(let slug): .problem(slug, details: nil) } }()
						let topic = topic.trimmingCharacters(in: .whitespaces)
						new.made?.topic = topic.isEmpty ? nil : topic
						try await outbox.add(new)
						target = Page(id: new.id, title: new.entry.title)
					}
					if !mine.isEmpty {
						var note = Capture(kind: .text, text: mine, page: target)
						note.t = starts
						try await outbox.add(note)
					}
				} else {
					for (capture, picture) in Incoming.captures(items, page: page, own: own) { try await outbox.add(capture, image: picture) }
				}
				// Send it now if that's quick. If not, the app sends it next time it opens.
				let api = API(base: Profile.server, passcode: { Passcode.read() })
				await withTaskGroup(of: Void.self) { group in
					group.addTask { _ = await outbox.flush(api) }
					group.addTask { try? await Task.sleep(for: .seconds(4)) }
					await group.next()
					group.cancelAll()
				}
				close(true)
			} catch {
				trouble = "Couldn't save that. \(error.localizedDescription)"
				busy = false
			}
		}
	}
}

/// A recording, as its first picture.
private struct Still: View {
	let file: URL
	@State private var image: CGImage?
	var body: some View {
		Group {
			if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() } else { Label("Recording", systemImage: "film") }
		}
		.frame(maxHeight: 220).task { image = await Clip.still(file) }
	}
}
