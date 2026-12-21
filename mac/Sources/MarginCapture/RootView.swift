import MarginCore
import SwiftUI

struct RootView: View {
	@ObservedObject private var store = Store.shared
	@Environment(\.openWindow) private var openWindow
	@State private var picking = false

	var body: some View {
		NavigationSplitView {
			List(selection: place) {
				if Store.isLocal { Label("Local copy", systemImage: "hammer").font(.callout.weight(.semibold)).selectionDisabled() }
				Section("Library") {
					Label("Everything", systemImage: "square.grid.2x2").tag(Route.everything)
					ForEach(Kind.all) { kind in
						Label(kind.many, systemImage: kind.symbol).badge(store.pages(kind.id).count).tag(Route.kind(kind.id))
					}
				}
				Section("Topics") {
					ForEach(store.topics, id: \.self) { Label($0, systemImage: "number").tag(Route.topic($0)) }
				}
				Section {
					Label("Trash", systemImage: "trash").tag(Route.trash)
					Label("Settings", systemImage: "gearshape").tag(Route.settings)
				}
			}
			.navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
			.safeAreaInset(edge: .bottom) { captureStatus }
		} detail: {
			NavigationStack(path: $store.path) {
				Group {
					switch store.route {
					case .everything: HomeView(title: "Everything", topic: nil)
					case .topic(let name): HomeView(title: name, topic: name).id(name)
					case .kind(let id): ShelfView(kind: Kind.of(id)).id(id)
					case .trash: TrashView()
					case .settings: SettingsView()
					}
				}
				.modifier(MainToolbar())
				.navigationDestination(for: String.self) { PageView(id: $0).id($0) }
			}
		}
		.sheet(item: $store.creating) { NewPageSheet(kind: $0) }
		.sheet(isPresented: $picking) {
			QuickPicker(prompt: "Capture to…", close: { picking = false }) { store.capture(to: $0) }
		}
		.alert("That didn't work", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) {
		} message: {
			Text(store.problem ?? "")
		}
		.tint(Look.adaptive(0x35524A, 0xC4D3CD))
		.onAppear { AppDelegate.openMain = { openWindow(id: "main") } }
	}

	/// Nothing is selected while a page is open, so clicking any row leaves the page, even the row you came from.
	private var place: Binding<Route?> {
		Binding(get: { store.path.isEmpty ? store.route : nil }, set: { if let new = $0 { store.go(new) } })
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
			ToolbarItem { SyncStatus() }
			ToolbarItem(placement: .primaryAction) {
				Menu {
					ForEach(Kind.all) { kind in
						Button("New \(kind.one)", systemImage: kind.symbol) { store.creating = kind }
					}
				} label: {
					Label("New", systemImage: "plus")
				} primaryAction: {
					if case .kind(let id) = store.route, store.path.isEmpty { store.creating = Kind.of(id) } else { store.creating = .page }
				}
				.help("New page (⌘N)")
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
	@State private var busy = false
	@State private var error = ""
	@FocusState private var typing: Bool

	private var label: String {
		switch kind {
		case .video: "YouTube link"
		case .problem: "LeetCode link or name"
		default: "Name"
		}
	}
	var body: some View {
		VStack(alignment: .leading, spacing: 18) {
			Text("New \(kind.one.lowercased())").font(Look.book(24))
			Picker("Kind", selection: $kind) {
				ForEach(Kind.all) { Label($0.one, systemImage: $0.symbol).tag($0) }
			}
			.pickerStyle(.segmented).labelsHidden()
			VStack(alignment: .leading, spacing: 12) {
				TextField(label, text: $name).focused($typing).font(.system(size: 16)).onSubmit(create)
				if kind == .book { TextField("Author", text: $author) }
				HStack {
					TextField("Topic", text: $topic, prompt: Text("Topic (optional)"))
					Menu("Topics") { ForEach(store.topics, id: \.self) { t in Button(t) { topic = t } } }.fixedSize()
				}
			}
			.textFieldStyle(.roundedBorder).controlSize(.large)
			Toggle("Save everything I capture here", isOn: $captureHere)
			if !error.isEmpty { Text(error).foregroundStyle(.red) }
			HStack {
				Spacer()
				Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
				Button(busy ? "Creating…" : "Create", action: create).keyboardShortcut(.defaultAction)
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
	}
	private func create() {
		let text = name.trimmingCharacters(in: .whitespaces)
		guard !busy, !text.isEmpty else { return }
		if kind == .video && Paste.youtube(text) == nil {
			error = "Paste the video's YouTube link."
			return
		}
		let url = Paste.link(text)?.absoluteString
		let title: String
		if kind == .problem, url != nil {
			guard let found = Paste.leetcode(text) else {
				error = "That isn't a LeetCode link. Type the problem's name instead."
				return
			}
			title = found
		} else {
			title = kind == .video ? "" : text
		}
		busy = true
		Task {
			let made = await store.make(
				kind, title: title, topic: topic.isEmpty && kind == .problem ? "DSA" : topic,
				author: author.isEmpty ? nil : author, url: url)
			if captureHere { store.capture(to: made) }
			dismiss()
			store.open(made)
		}
	}
}
