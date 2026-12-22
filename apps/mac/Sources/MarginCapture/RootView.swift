import MarginCore
import SwiftUI

struct RootView: View {
	@ObservedObject private var lock = Lock.shared
	@Environment(\.openWindow) private var openWindow
	var body: some View {
		Group { if lock.locked { LockView() } else { MainView() } }
			.onAppear { AppDelegate.openMain = { openWindow(id: "main") } }
	}
}

struct MainView: View {
	@ObservedObject private var store = Store.shared
	@State private var picking = false

	var body: some View {
		NavigationSplitView {
			List(selection: place) {
				if Store.isLocal { Label("Local copy", systemImage: "hammer").font(.callout.weight(.semibold)).selectionDisabled() }
				if Profile.hasFinds {
					Picker("Side", selection: Binding(get: { store.onFinds }, set: { store.go($0 ? .finds("") : .everything) })) {
						Text(Words.notes).tag(false)
						Text(Kind.find.many).tag(true)
					}
					.pickerStyle(.segmented).labelsHidden().selectionDisabled()
				}
				if store.onFinds { finds } else {
					Section("Library") {
						Label(Words.everything, systemImage: "square.grid.2x2").tag(Route.everything)
						ForEach(Kind.all) { kind in
							Label(kind.many, systemImage: kind.symbol).badge(store.pages(kind.id).count).tag(Route.kind(kind.id))
						}
						Label(Words.history, systemImage: "clock.arrow.circlepath").tag(Route.history)
					}
					Section("Topics") {
						ForEach(store.topics, id: \.self) { Label($0, systemImage: "number").tag(Route.topic($0)) }
					}
				}
				Section {
					Label(Words.trash, systemImage: "trash").tag(Route.trash)
					Label("Settings", systemImage: "gearshape").tag(Route.settings)
				}
			}
			.navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
			.safeAreaInset(edge: .bottom) { if !store.onFinds { captureStatus } }
		} detail: {
			NavigationStack(path: $store.path) {
				Group {
					switch store.route {
					case .everything: HomeView(title: Words.everything, topic: nil)
					case .history: HistoryView(open: store.open)
					case .topic(let name): HomeView(title: name, topic: name).id(name)
					case .kind(let id): ShelfView(kind: Kind.of(id)).id(id)
					case .finds(let type): FindsView(only: type)
					case .trash: TrashView()
					case .settings: SettingsView()
					}
				}
				.modifier(MainToolbar())
				.navigationDestination(for: String.self) { id in
					if store.entry(id)?.isFind == true { FindPage(id: id, around: store.wall.contains(id) ? store.wall : []).id(id) } else { PageView(id: id).id(id) }
				}
			}
		}
		.sheet(item: $store.creating) { NewPageSheet(kind: $0) }
		.sheet(item: $store.saving) { FindSheet(draft: $0) { store.saving = nil } }
		.sheet(isPresented: $picking) {
			QuickPicker(prompt: "Capture to…", close: { picking = false }) { store.capture(to: $0) }
		}
		.alert("That didn't work", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) {
		} message: {
			Text(store.problem ?? "")
		}
		.tint(Look.adaptive(0x35524A, 0xC4D3CD))
	}

	/// Nothing is selected while a page is open, so clicking any row leaves the page, even the row you came from.
	private var place: Binding<Route?> {
		Binding(get: { store.path.isEmpty ? store.route : nil }, set: { if let new = $0 { store.go(new) } })
	}

	@ViewBuilder private var finds: some View {
		Section(Kind.find.many) {
			Label(Words.all, systemImage: "bookmark").badge(store.finds.count).tag(Route.finds(""))
			ForEach(FindType.all) { t in
				Label { Text(t.many) } icon: { Ribbon().fill(t.color).frame(width: 11, height: 17) }
					.badge(store.finds.filter { FindType.of($0.meta.type) == t }.count).tag(Route.finds(t.id))
			}
		}
	}

	/// Always in view, so there's never a question about where a capture is going.
	private var captureStatus: some View {
		VStack(alignment: .leading, spacing: 10) {
			if let page = store.page {
				Button {
					if let e = store.entry(page.id) { store.open(e) }
				} label: {
					VStack(alignment: .leading, spacing: 2) {
						Label("Capturing to", systemImage: "record.circle").font(.caption).foregroundStyle(.secondary)
						Text(page.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
					}
					.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				Toggle("Save what I copy", isOn: $store.copies).toggleStyle(.switch).controlSize(.mini).font(.callout)
				HStack {
					Button("Change") { picking = true }
					Button("Stop") { store.stopCapturing() }
				}
				.controlSize(.small)
			} else {
				Text("Not capturing").font(.system(size: 13, weight: .semibold))
				Button("Choose a page") { picking = true }.controlSize(.small)
			}
		}
		.padding(12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(
			store.page == nil ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(Look.marker.opacity(0.22)),
			in: RoundedRectangle(cornerRadius: 12, style: .continuous))
		.padding(10)
	}
}

/// On every screen, including an open page.
struct MainToolbar: ViewModifier {
	@ObservedObject private var store = Store.shared
	func body(content: Content) -> some View {
		content.toolbar {
			ToolbarItem { ThemeButton() }
			ToolbarItem { SyncStatus() }
			ToolbarItem(placement: .primaryAction) {
				if store.onFinds {
					Button(Words.saveFind, systemImage: "plus") { store.saving = FindDraft() }.help("\(Words.saveFind) (⇧⌘N)")
				} else {
					Menu {
						ForEach(Kind.all) { kind in
							Button("\(Words.new) \(kind.one.lowercased())", systemImage: kind.symbol) { store.creating = kind }
						}
					} label: {
						Label(Words.new, systemImage: "plus")
					} primaryAction: {
						if case .kind(let id) = store.route, store.path.isEmpty { store.creating = Kind.of(id) } else { store.creating = .page }
					}
					.help("New page (⌘N)")
				}
			}
		}
	}
}

struct SyncStatus: View {
	@ObservedObject private var store = Store.shared
	private var offline: Bool { if case .trouble = store.connection { true } else { false } }
	private var text: String {
		if store.waiting > 0 { return "\(store.waiting) waiting to sync" }
		if case .trouble(let why) = store.connection { return why }
		return store.synced.map { "Synced \($0.formatted(date: .omitted, time: .shortened))" } ?? "Syncing…"
	}
	var body: some View {
		Button { Task { await store.sync() } } label: {
			Label(
				offline ? "Offline" : "Sync",
				systemImage: offline ? "icloud.slash" : store.waiting > 0 ? "arrow.triangle.2.circlepath.icloud" : "checkmark.icloud")
		}
		.help(text)
		.accessibilityValue(text)
	}
}

struct NewPageSheet: View {
	@State var kind: Kind
	@ObservedObject private var store = Store.shared
	@Environment(\.dismiss) private var dismiss
	@State private var name = ""
	@State private var author = ""
	@State private var topic = ""
	@State private var captureHere = true
	@State private var found: [API.Book] = []
	@State private var picked: API.Book?
	@State private var chapters = ""
	@State private var status = ""
	@State private var busy = false
	@State private var error = ""
	@FocusState private var typing: Bool

	private var label: String {
		switch kind {
		case .video: Words.videoField
		case .problem: Words.problemField
		case .book: "\(Words.name). Start typing to search"
		default: Words.name
		}
	}
	/// Only looks things up. Everything it fills in can still be changed.
	@ViewBuilder private var bookFields: some View {
		if !found.isEmpty {
			ScrollView {
				VStack(spacing: 0) {
					ForEach(found) { book in
						Button { pick(book) } label: {
							HStack(spacing: 12) {
								AsyncImage(url: book.cover.flatMap { URL(string: "https://covers.openlibrary.org/b/id/\($0)-S.jpg") }) {
									$0.resizable().aspectRatio(contentMode: .fill)
								} placeholder: {
									Look.sunk
								}
								.frame(width: 30, height: 42).clipShape(RoundedRectangle(cornerRadius: 3))
								VStack(alignment: .leading, spacing: 2) {
									Text(book.title).lineLimit(1)
									Text([book.author, book.year.map(String.init) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
										.font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
								}
								Spacer()
							}
							.padding(.vertical, 5).contentShape(Rectangle())
						}
						.buttonStyle(.plain)
						Divider()
					}
				}
			}
			.frame(height: 190)
		}
		TextField(Words.author, text: $author)
		Text(Words.chaptersField).font(.callout)
		TextEditor(text: $chapters).font(.system(size: 13)).frame(height: 130)
			.scrollContentBackground(.hidden).padding(6).background(Look.sunk, in: RoundedRectangle(cornerRadius: 8))
		if !status.isEmpty {
			Text(status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
		}
	}
	private func search() async {
		let text = name.trimmingCharacters(in: .whitespaces)
		guard kind == .book, text.count >= 3, text != picked?.title else {
			found = []
			return
		}
		picked = nil
		// Wait for a pause in the typing. Another key press cancels this and starts over.
		guard (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
		status = Words.searching
		do {
			let books = try await store.api.books(text)
			guard !Task.isCancelled else { return }
			found = books
			status = books.isEmpty ? Words.noBook : ""
		} catch {
			if !Task.isCancelled { status = "Can't search right now. You can still type the details yourself." }
		}
	}
	private func pick(_ book: API.Book) {
		picked = book
		name = book.title
		author = book.author
		found = []
		chapters = ""
		status = Words.findingChapters
		Task {
			let result = try? await store.api.chapters(of: book)
			guard picked == book else { return }
			// Don't write over chapters typed or pasted while waiting.
			if let result, chapters.isEmpty { chapters = result.chapters.joined(separator: "\n") }
			status =
				result?.source.map {
					"Found \(result?.chapters.count ?? 0) chapters in \($0 == "Open Library" ? $0 : "the \($0)"). Check them against your edition."
				} ?? Words.noChapters
		}
	}
	var body: some View {
		VStack(alignment: .leading, spacing: 18) {
			Text("\(Words.new) \(kind.one.lowercased())").font(Look.book(24))
			Picker("Kind", selection: $kind) {
				ForEach(Kind.all) { Label($0.one, systemImage: $0.symbol).tag($0) }
			}
			.pickerStyle(.segmented).labelsHidden()
			VStack(alignment: .leading, spacing: 12) {
				TextField(label, text: $name).focused($typing).font(.system(size: 16)).onSubmit(create)
				if kind == .book { bookFields }
				TopicField(topic: $topic)
			}
			.textFieldStyle(.roundedBorder).controlSize(.large)
			Toggle("Save everything I capture here", isOn: $captureHere)
			if !error.isEmpty { Text(error).foregroundStyle(.red) }
			HStack {
				Spacer()
				Button(Words.cancel) { dismiss() }.keyboardShortcut(.cancelAction)
				Button(busy ? Words.creating : Words.create, action: create).keyboardShortcut(.defaultAction)
					.disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
			}
		}
		.padding(24)
		.frame(width: 480)
		.onAppear {
			typing = true
			if case .topic(let t) = store.route { topic = t }
		}
		.onChange(of: kind) { error = "" }
		.task(id: [kind.id, name]) { await search() }
	}
	private func create() {
		let text = name.trimmingCharacters(in: .whitespaces)
		guard !busy, !text.isEmpty else { return }
		if kind == .video && Paste.youtube(text) == nil {
			error = Words.notYouTube
			return
		}
		let url = Paste.link(text)?.absoluteString
		let title: String
		if kind == .problem, url != nil {
			if Paste.leetcode(text) == nil {
				error = Words.notLeetCode
				return
			}
			title = ""
		} else {
			title = kind == .video ? "" : text
		}
		busy = true
		Task {
			let made = await store.make(
				kind, title: title, topic: topic.isEmpty && kind == .problem ? "DSA" : topic,
				author: kind != .book || author.isEmpty ? nil : author, url: url,
				cover: kind == .book ? picked?.cover : nil, chapters: kind == .book ? Paste.chapters(chapters) : [])
			if captureHere { store.capture(to: made) }
			dismiss()
			store.open(made)
		}
	}
}
