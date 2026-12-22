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
	/// Set when a YouTube video is being shared. It gets its own page instead of a link on another one.
	@State private var video: String?
	@State private var starts: Double?
	@State private var details: API.Video?
	@State private var looking = false
	/// The page this video already has.
	@State private var known: Entry?
	@State private var library: [Entry] = []
	@State private var topics: [String] = []
	@State private var topic = ""

	var body: some View {
		NavigationStack {
			Form {
				Section { if let video { card(video) } else { preview } }
				Section { TextField(video != nil && known == nil ? Words.whySave : Words.ownWords, text: $own, axis: .vertical).lineLimit(2...6) }
				if video != nil {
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
					Button(Words.save, systemImage: "checkmark", action: save).disabled(busy || items?.isEmpty != false || (known != nil && mine.isEmpty))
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
			let read = await Incoming.read(providers, title: title, words: words)
			let link = read.lazy.compactMap { item -> String? in
				switch item {
				case .link(let url, _): url.absoluteString
				// The YouTube app may send the address among other words.
				case .words(let text, _): text.count < 400 ? text : nil
				case .picture: nil
				}
			}.first { Paste.youtube($0) != nil }
			if let link, let id = Paste.youtube(link) {
				video = id
				starts = Paste.start(link)
				self.known = library.first { $0.kind == "video" && $0.meta.youtube == id }
				items = read
				if self.known == nil { await look(id) }
			} else {
				items = read
			}
		}
	}
	/// Some apps give the address again instead of a title.
	private var given: String? { title.flatMap { $0.contains("://") ? nil : $0 } }
	private var mine: String { own.trimmingCharacters(in: .whitespacesAndNewlines) }
	private func look(_ id: String) async {
		looking = true
		details = await API(base: Profile.server, passcode: { Passcode.read() }).video(id)
		looking = false
		if topic.isEmpty, let details { topic = Videos.topic(title: details.title, author: details.author, in: library, topics: topics) ?? "" }
	}
	private func card(_ id: String) -> some View {
		let length = known?.meta.length ?? details?.length
		let chapters = (known?.meta.chapters ?? details?.chapters)?.count ?? 0
		let name = [known?.title, details?.title, given].compactMap { $0 }.first { !$0.isEmpty }
		let about = [known?.meta.author ?? details?.author, length.map(clock), chapters > 0 ? "\(chapters) chapters" : nil].compactMap { $0 }
		return HStack(alignment: .top, spacing: 14) {
			AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: { Look.sunk }
				.frame(width: 120, height: 68).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
			VStack(alignment: .leading, spacing: 4) {
				Text(name ?? (looking ? Words.searching : "YouTube video")).font(Look.book(17)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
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
				if let video {
					var target = known.map { Page(id: $0.id, title: $0.name) }
					if target == nil {
						let made = Capture.video(video, title: details == nil ? given : nil, topic: topic, details: details)
						try await outbox.add(made)
						target = Page(id: made.id, title: made.entry.title)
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
