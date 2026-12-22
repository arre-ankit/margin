import MarginCore
import SwiftUI

extension View {
	/// A scroll view is only as wide as what's in it, so an empty one would squeeze its "nothing here" message into a strip.
	func fillsScreen() -> some View { frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.ground) }
}

struct HomeView: View {
	var topic: String?
	@ObservedObject private var store = Store.shared
	@Environment(\.horizontalSizeClass) private var size
	@Environment(\.open) private var open
	@State private var limit = 60
	@State private var creating = false
	var body: some View {
		let all = store.entries.filter { $0.kind != "chapter" && !$0.isBareTry && (topic == nil || $0.topic == topic) }
		ScrollView {
			Wall(items: Array(all.prefix(limit)), columns: size == .regular ? 3 : 1).padding(.horizontal, 16).padding(.top, 4)
			if all.count > limit { Button(Words.showMore) { limit += 60 }.buttonStyle(.glass).padding() }
		}
		.fillsScreen()
		.overlay {
			if all.isEmpty {
				ContentUnavailableView(
					"Nothing here yet", systemImage: "square.grid.2x2",
					description: Text("Press + to start a page, or share something to Margin from another app."))
			}
		}
		.navigationTitle(topic ?? Words.everything)
		.toolbar {
			// Everything already has a + from its tab.
			if topic != nil { ToolbarItem(placement: .topBarTrailing) { Button(Words.new, systemImage: "plus") { creating = true } } }
		}
		.sheet(isPresented: $creating) { NewPageSheet(kind: .page, inTopic: topic) { open($0) } }
		.refreshable { await store.sync() }
	}
}

struct Wall: View {
	let items: [Entry]
	let columns: Int
	var body: some View {
		if columns == 1 {
			LazyVStack(spacing: 14) { ForEach(items) { tile($0) } }
		} else {
			HStack(alignment: .top, spacing: 14) {
				ForEach(0..<columns, id: \.self) { c in
					LazyVStack(spacing: 14) { ForEach(items.enumerated().filter { $0.offset % columns == c }.map(\.element)) { tile($0) } }
				}
			}
		}
	}
	@ViewBuilder private func tile(_ e: Entry) -> some View {
		if e.isSnippet { NoteCard(e: e) } else { PageCard(e: e) }
	}
}

struct NoteCard: View {
	let e: Entry
	@ObservedObject private var store = Store.shared
	@Environment(\.open) private var open
	@State private var showing = false
	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			TryLabel(e: e)
			if e.meta.type == "quote", let shape = e.shape {
				RichText(shape, size: 16, serif: true)
			} else if e.meta.type == "quote" {
				Text(e.extra).font(Look.book(18, .regular)).lineSpacing(5)
			} else {
				NoteBody(e: e, showing: $showing)
			}
			if !e.body.isEmpty && e.meta.type != "code" {
				RichText(e.body, size: 15).foregroundStyle(e.meta.type == "text" ? Color.primary : Look.pen)
			}
			HStack(spacing: 6) {
				Text([e.meta.anchor.map { "p. \($0.page)" }, e.meta.t.map(clock), store.origin(e).isEmpty ? e.topic : store.origin(e)].compactMap { $0 }.joined(separator: " · "))
					.lineLimit(1)
				if e.pending { PendingMark() }
			}
			.font(.footnote).foregroundStyle(.secondary)
		}
		.padding(18).frame(maxWidth: .infinity, alignment: .leading)
		.background(Look.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
		.contentShape(Rectangle())
		.onTapGesture { open(e) }
		.accessibilityAddTraits(.isButton)
		.modifier(NoteMenu(e: e, showing: $showing))
	}
}

struct Cover: View {
	let e: Entry
	var body: some View {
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
				Text(e.title).font(Look.book(17)).foregroundStyle(Color(white: 0.95)).multilineTextAlignment(.leading).minimumScaleFactor(0.6)
					.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
					.background(Color(red: 0.173, green: 0.29, blue: 0.267))
			}
		}
		.aspectRatio(2 / 3, contentMode: .fit)
		.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
	}
}

struct PageCard: View {
	let e: Entry
	@ObservedObject private var store = Store.shared
	@Environment(\.open) private var open
	var body: some View {
		Button { open(e) } label: {
			HStack(spacing: 16) {
				if e.kind == "book" { Cover(e: e).frame(width: 58) }
				if let id = e.meta.youtube {
					AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: { Look.sunk }
						.frame(width: 104, height: 58).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
				}
				VStack(alignment: .leading, spacing: 4) {
					Text(e.name).font(Look.book(19)).multilineTextAlignment(.leading)
					HStack(spacing: 6) {
						if store.page?.id == e.id { Image(systemName: "record.circle").accessibilityLabel("Capturing here") }
						Text(e.detail).lineLimit(2).multilineTextAlignment(.leading)
						if e.pending { PendingMark() }
					}
					.font(.footnote).foregroundStyle(.secondary)
				}
				Spacer(minLength: 0)
			}
			.padding(16).frame(maxWidth: .infinity, alignment: .leading)
			.background(Look.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
		}
		.buttonStyle(.plain)
		.contextMenu {
			Button("Capture here", systemImage: "record.circle") { store.capture(to: e) }
			Button("Open on the website", systemImage: "safari") { Device.open(store.webURL(e.id)) }
		}
	}
}

struct LibraryView: View {
	@ObservedObject private var store = Store.shared
	var body: some View {
		List {
			Section {
				ForEach(Kind.all) { k in
					NavigationLink(value: Place.shelf(k)) { Label(k.many, systemImage: k.symbol).badge(store.pages(k.id).count) }
				}
			}
			Section("Topics") {
				ForEach(store.topics, id: \.self) { t in NavigationLink(value: Place.topic(t)) { Label(t, systemImage: "number") } }
			}
			Section {
				NavigationLink(value: Place.trash) { Label(Words.trash, systemImage: "trash") }
				NavigationLink(value: Place.settings) { Label("Settings", systemImage: "gearshape") }
			}
		}
		.scrollContentBackground(.hidden).background(Look.ground)
		.navigationTitle("Library")
		.refreshable { await store.sync() }
	}
}

struct ShelfView: View {
	let kind: Kind
	@ObservedObject private var store = Store.shared
	@Environment(\.open) private var open
	@State private var creating = false
	@State private var only = ""
	var body: some View {
		let all = store.pages(kind.id)
		let groups = Dictionary(grouping: all.filter { store.fits($0, only) }) { $0.topic ?? Words.noTopic }
		let names = groups.keys.sorted { ($0 == Words.noTopic ? 1 : 0, $0) < ($1 == Words.noTopic ? 1 : 0, $1) }
		ScrollView {
			VStack(alignment: .leading, spacing: 28) {
				if kind == .video && !all.isEmpty { WatchFilter(only: $only) }
				if kind == .problem && !all.isEmpty { ProblemFilter(only: $only) }
				ForEach(names, id: \.self) { topic in
					VStack(alignment: .leading, spacing: 12) {
						Text(topic).font(.headline).padding(.horizontal, 4)
						if kind == .book {
							LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 16, alignment: .top)], spacing: 22) {
								ForEach(groups[topic] ?? []) { book in
									Button { open(book) } label: {
										VStack(alignment: .leading, spacing: 8) {
											Cover(e: book)
											Text(book.name).font(Look.book(16)).lineLimit(2).multilineTextAlignment(.leading)
											if let author = book.meta.author { Text(author).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
										}
									}
									.buttonStyle(.plain)
								}
							}
						} else {
							LazyVStack(spacing: 14) { ForEach(groups[topic] ?? []) { PageCard(e: $0) } }
						}
					}
				}
			}
			.padding(16)
		}
		.fillsScreen()
		.overlay {
			if all.isEmpty {
				ContentUnavailableView {
					Label("No \(kind.many.lowercased()) yet", systemImage: kind.symbol)
				} description: {
					Text(kind.empty)
				} actions: {
					Button("\(Words.new) \(kind.one.lowercased())") { creating = true }.buttonStyle(.glassProminent).foregroundStyle(Look.ground)
				}
			}
		}
		.navigationTitle(kind.many)
		.toolbar { ToolbarItem(placement: .topBarTrailing) { Button(Words.new, systemImage: "plus") { creating = true } } }
		.sheet(isPresented: $creating) { NewPageSheet(kind: kind) { open($0) } }
		.refreshable { await store.sync() }
	}
}

struct SearchView: View {
	@ObservedObject private var store = Store.shared
	@Environment(\.open) private var open
	@State private var text = ""
	var body: some View {
		let found = text.isEmpty ? [] : store.search(text, in: store.entries)
		let likes = text.isEmpty ? [] : store.search(text, in: store.finds)
		List {
			if !likes.isEmpty { Section { AlsoInFinds(text: text) } }
			ForEach(found.prefix(80)) { e in Button { open(e) } label: { Row(e: e) }.tint(.primary) }
		}
			.scrollContentBackground(.hidden).background(Look.ground)
			.overlay {
				if text.isEmpty {
					ContentUnavailableView(Words.searchEverything, systemImage: "magnifyingglass", description: Text("Titles, highlights, your own words and code."))
				} else if found.isEmpty && likes.isEmpty {
					ContentUnavailableView.search(text: text)
				}
			}
			.searchable(text: $text, prompt: Words.searchEverything)
			.navigationTitle("Search")
	}
}

struct TrashView: View {
	@ObservedObject private var store = Store.shared
	@State private var trash: API.Trash?
	@State private var trouble = ""
	@State private var doomed: API.Trashed?
	var body: some View {
		List {
			if let trash, !trash.entries.isEmpty {
				Section {
					ForEach(trash.entries) { item in
						let left = max(0, Int((item.deleted.addingTimeInterval(Double(trash.days) * 86400).timeIntervalSinceNow / 86400).rounded(.up)))
						VStack(alignment: .leading, spacing: 3) {
							Text(item.entry.name).lineLimit(2)
							Text(
								[
									Kind.of(item.entry.kind).one, item.inside > 0 ? "with \(item.inside) more inside" : nil,
									left == 1 ? "1 day left" : "\(left) days left",
								].compactMap { $0 }.joined(separator: " · ")
							).font(.footnote).foregroundStyle(.secondary)
							HStack {
								Button(Words.restore) { act { try await store.api.restore(item.id) } }.buttonStyle(.bordered)
								Button("\(Words.deleteNow)…", role: .destructive) { doomed = item }.buttonStyle(.borderless)
							}
							.font(.subheadline).padding(.top, 6)
						}
						.padding(.vertical, 4)
					}
				} footer: {
					Text("Things stay here for \(trash.days) days, then they're gone for good.")
				}
			}
		}
		.scrollContentBackground(.hidden).background(Look.ground)
		.overlay {
			if !trouble.isEmpty {
				ContentUnavailableView("Can't open the trash", systemImage: "icloud.slash", description: Text(trouble))
			} else if let trash, trash.entries.isEmpty {
				ContentUnavailableView(Words.trashEmpty, systemImage: "trash", description: Text("Anything you delete stays here for \(trash.days) days."))
			}
		}
		.navigationTitle(Words.trash)
		.task(id: store.synced) { await load() }
		.confirmationDialog(
			"Delete “\(doomed?.entry.name ?? "")” for good?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }),
			titleVisibility: .visible, presenting: doomed
		) { item in
			Button(Words.deleteForGood, role: .destructive) { act { try await store.api.destroy(item.id) } }
		} message: { _ in
			Text("This can't be undone.")
		}
	}
	private func act(_ job: @escaping () async throws -> Void) {
		Task {
			do { try await job() } catch { store.problem = error.localizedDescription }
			await store.sync()
			await load()
		}
	}
	private func load() async {
		do {
			trash = try await store.api.trash()
			trouble = ""
		} catch { trouble = error.localizedDescription }
	}
}

struct SettingsView: View {
	@ObservedObject private var store = Store.shared
	@ObservedObject private var lock = Lock.shared
	@State private var address = Store.shared.server.absoluteString
	@State private var passcode = Passcode.read() ?? ""
	@State private var saved = Passcode.read() ?? ""
	@State private var error = ""
	private var changed: Bool { Clean.server(address) != store.server || passcode != saved }
	var body: some View {
		Form {
			Section {
				LabeledContent("Status") {
					switch store.connection {
					case .unknown: Text("Connecting…")
					case .online: Text("Connected")
					case .trouble(let why): Text(why).foregroundStyle(.red)
					}
				}
				TextField("Address", text: $address).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
				SecureField("Passcode", text: $passcode).textContentType(.password)
				if !error.isEmpty { Text(error).foregroundStyle(.red) }
				if changed { Button("Connect", action: connect) }
			} header: {
				Text("Sync")
			} footer: {
				Text("Everything is saved on this \(Device.name) first, then synced to the website.")
			}
			Section {
				Toggle("Open with \(Lock.method)", isOn: Binding(get: { lock.isOn }, set: { on in Task { await lock.set(on) } })).disabled(!Lock.available)
			} header: {
				Text(Words.security)
			} footer: {
				Text(
					Lock.available
						? "Asks when Margin opens, and after 15 minutes away." : "Set a passcode for your \(Device.name) first.")
			}
			Section("Save from other apps") {
				Label("Select text, a link or a picture, tap Share, then choose Margin.", systemImage: "square.and.arrow.up")
				Label("Or copy it, then tap Paste in the bar above the tabs.", systemImage: "doc.on.clipboard")
			}
		}
		.scrollContentBackground(.hidden).background(Look.ground)
		.navigationTitle("Settings")
	}
	private func connect() {
		guard let url = Clean.server(address) else {
			error = "Use an https:// address, or localhost."
			return
		}
		error = ""
		address = url.absoluteString
		saved = passcode
		store.connect(to: url, passcode: passcode)
	}
}
