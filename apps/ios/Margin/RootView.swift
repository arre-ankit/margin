import MarginCore
import PhotosUI
import SwiftUI

enum Place: Hashable {
	case page(String, focus: String?), shelf(Kind), topic(String), history, find(String, around: [String]), trash, settings
}

/// Opens something in whichever tab you're in.
struct Opener {
	var go: (Place) -> Void = { _ in }
	@MainActor func callAsFunction(_ e: Entry) {
		if e.isFind { go(.find(e.id, around: [])) } else if e.isSnippet { if let parent = e.parent_id { go(.page(parent, focus: e.id)) } } else { go(.page(e.id, focus: nil)) }
	}
}
extension EnvironmentValues { @Entry var open = Opener() }

/// Whether a page is on screen.
@MainActor
final class Reading: ObservableObject {
	static let shared = Reading()
	@Published private var open: Set<UUID> = []
	var isOpen: Bool { !open.isEmpty }
	func set(_ id: UUID, _ on: Bool) { if on { open.insert(id) } else { open.remove(id) } }
}

struct RootView: View {
	@ObservedObject private var store = Store.shared
	@State private var welcomed = Store.isLocal || Passcode.read() != nil
	@State private var tab = 0
	@State private var choosing = false
	@ObservedObject private var reading = Reading.shared

	var body: some View {
		if !welcomed {
			WelcomeView { welcomed = true }
		} else {
			TabView(selection: $tab) {
				Tab(Words.everything, systemImage: "square.grid.2x2", value: 0) { Stack { HomeView() } }
				Tab("Library", systemImage: "books.vertical", value: 1) { Stack { LibraryView() } }
				Tab(Words.history, systemImage: "clock.arrow.circlepath", value: 4) { Stack { History() } }
				if Profile.hasFinds { Tab(Kind.find.many, systemImage: "bookmark", value: 3) { FindsView() } }
				Tab(value: 2, role: .search) { Stack { SearchView() } }
			}
			.tabBarMinimizeBehavior(.onScrollDown)
			// A page has its own place to write, so the bar steps aside there.
			.tabViewBottomAccessory(isEnabled: !reading.isOpen) { if tab == 3 { FindBar { choosing = true } } else { CaptureBar() } }
			.onChange(of: store.route) { _, new in
				guard case .finds = new else { return }
				tab = 3
				// So it can ask again.
				store.go(.everything)
			}
			.sheet(item: $store.saving) { FindSheet(draft: $0) }
			.modifier(FromPhotos(choosing: $choosing))
			.alert("That didn't work", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) {
			} message: {
				Text(store.problem ?? "")
			}
		}
	}
}

/// One tab's screens, with its own way back.
struct Stack<Content: View>: View {
	@ViewBuilder let content: Content
	@ObservedObject private var store = Store.shared
	@State private var path: [Place] = []
	@State private var creating: Kind?
	var body: some View {
		NavigationStack(path: $path) {
			content
				.toolbar {
					ToolbarItem(placement: .topBarTrailing) { ThemeButton() }
					ToolbarItem(placement: .topBarTrailing) { SyncStatus() }
					ToolbarSpacer(.fixed, placement: .topBarTrailing)
					ToolbarItem(placement: .topBarTrailing) {
						Menu {
							ForEach(Kind.all) { k in Button("\(Words.new) \(k.one.lowercased())", systemImage: k.symbol) { creating = k } }
						} label: {
							Label(Words.new, systemImage: "plus")
						}
					}
				}
				.navigationDestination(for: Place.self) { place in
					switch place {
					case .page(let id, let focus): PageView(id: id, focus: focus)
					case .shelf(let kind): ShelfView(kind: kind)
					case .history: History()
					case .topic(let name): TopicView(topic: name)
					case .find(let id, let around): OneFind(id: id, around: around)
					case .trash: TrashView()
					case .settings: SettingsView()
					}
				}
		}
		.environment(\.open, Opener { path.append($0) })
		.sheet(item: $creating) { kind in
			NewPageSheet(kind: kind) { path.append(.page($0.id, focus: nil)) }
		}
	}
}

struct History: View {
	@Environment(\.open) private var open
	var body: some View { HistoryView(open: { open($0) }) }
}

struct SyncStatus: View {
	@ObservedObject private var store = Store.shared
	private var offline: Bool { if case .trouble = store.connection { true } else { false } }
	private var detail: String {
		if case .trouble(let why) = store.connection { return why }
		if store.waiting > 0 { return "\(store.waiting) waiting to sync" }
		return store.synced.map { "Synced \($0.formatted(date: .omitted, time: .shortened))" } ?? "Syncing…"
	}
	var body: some View {
		Menu {
			Section(detail) { Button("Sync now", systemImage: "arrow.clockwise") { Task { await store.sync() } } }
		} label: {
			Label(
				offline ? "Offline" : "Sync",
				systemImage: offline ? "icloud.slash" : store.waiting > 0 ? "arrow.triangle.2.circlepath.icloud" : "checkmark.icloud")
		}
		.accessibilityValue(detail)
	}
}

/// Always at hand above the tabs, like the player in Music: where captures go, and the quickest ways to make one.
struct CaptureBar: View {
	@ObservedObject private var store = Store.shared
	@Environment(\.tabViewBottomAccessoryPlacement) private var placement
	@State private var choosing = false
	@State private var writing = false
	@State private var camera = false
	var body: some View {
		HStack(spacing: 6) {
			Button { choosing = true } label: {
				HStack(spacing: 10) {
					Image(systemName: store.page == nil ? "record.circle" : "record.circle.fill")
						.foregroundStyle(store.page == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Look.adaptive(0xB08900, 0xFFE04A)))
					VStack(alignment: .leading, spacing: 0) {
						if placement != .inline { Text(store.page == nil ? "Not capturing" : "Capturing to").font(.caption2).foregroundStyle(.secondary) }
						Text(store.page?.title ?? "Choose a page").font(.subheadline.weight(.semibold)).lineLimit(1)
					}
					Spacer(minLength: 0)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			if placement != .inline {
				PasteButton(supportedContentTypes: Incoming.types) { providers in
					Task { await Grab.save(await Incoming.read(providers)) }
				}
				.labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(Color(uiColor: .tertiarySystemFill)).foregroundStyle(.primary)
			}
			Button("Take a picture", systemImage: "camera") { camera = true }.labelStyle(.iconOnly).padding(8)
			if placement != .inline { Button(Words.addNote, systemImage: "square.and.pencil") { writing = true }.labelStyle(.iconOnly).padding(8) }
		}
		.padding(.horizontal, 14)
		.sheet(isPresented: $choosing) { PagePicker(title: "Capture to…", stops: true) { store.capture(to: $0) } }
		.sheet(isPresented: $writing) { NoteSheet() }
		.fullScreenCover(isPresented: $camera) { Camera { image in Task { await Grab.save([.picture(image)]) } }.ignoresSafeArea() }
	}
}

@MainActor
enum Grab {
	static func save(_ all: [Incoming]) async {
		let page = Store.shared.page
		// A video or a problem gets its own page, unless you're collecting things on another one.
		if page == nil, all.count == 1, case .link(let url, _) = all[0] {
			let link = url.absoluteString
			if let kind = Paste.youtube(link) != nil ? Kind.video : Paste.leetcode(link) != nil ? .problem : nil {
				let made = await Store.shared.make(kind, title: "", url: link)
				return Toast.show("Saved to \(kind.many)", made.title)
			}
		}
		let captures = Incoming.captures(all, page: page)
		if captures.isEmpty { return Toast.show("Nothing to paste", "Copy some text or a picture first.", bad: true) }
		for (capture, picture) in captures { await Store.shared.save(capture, image: picture) }
		Toast.show("Saved to \(page?.title ?? Words.everything)", captures[0].0.kind == .image ? Words.picture : captures[0].0.text)
	}
}

struct NoteSheet: View {
	@ObservedObject private var store = Store.shared
	@Environment(\.dismiss) private var dismiss
	@State private var text = ""
	@FocusState private var typing: Bool
	private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
	var body: some View {
		NavigationStack {
			TextEditor(text: $text).font(.body).focused($typing).scrollContentBackground(.hidden).padding(.horizontal, 16)
				.background(Look.ground)
				.navigationTitle(store.page?.title ?? Words.everything).navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
					ToolbarItem(placement: .confirmationAction) {
						Button(Words.save, systemImage: "checkmark") {
							let capture = Capture(kind: .text, text: words, page: store.page)
							dismiss()
							Task { await store.save(capture) }
						}
						.disabled(words.isEmpty)
					}
				}
		}
		.onAppear { typing = true }
		.interactiveDismissDisabled(!words.isEmpty)
	}
}

/// Find a page, or make one with that name.
struct PagePicker: View {
	let title: String
	var stops = false
	var canCreate = true
	var hiding: String?
	let onPick: (Entry) -> Void
	@ObservedObject private var store = Store.shared
	@Environment(\.dismiss) private var dismiss
	@State private var text = ""
	private var name: String { text.trimmingCharacters(in: .whitespaces) }
	private var found: [Entry] {
		let pages = store.entries.filter { !$0.isSnippet && $0.id != hiding }
		if !name.isEmpty { return Array(store.search(name, in: pages).prefix(40)) }
		let recent = store.recent.compactMap { store.entry($0.id) }.filter { $0.id != hiding }
		return Array((recent + pages.filter { p in !recent.contains { $0.id == p.id } }).prefix(40))
	}
	var body: some View {
		NavigationStack {
			List {
				if canCreate, !name.isEmpty, !found.contains(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
					Button("\(Words.new) \(Kind.page.one.lowercased()) “\(name)”", systemImage: "plus") {
						let title = name
						dismiss()
						Task { onPick(await store.make(.page, title: title)) }
					}
				}
				ForEach(found) { e in
					Button {
						dismiss()
						onPick(e)
					} label: {
						HStack {
							Row(e: e)
							if stops && store.page?.id == e.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
						}
					}
					.tint(.primary)
				}
				if stops && store.page != nil && name.isEmpty {
					Button("Stop capturing", role: .destructive) {
						store.stopCapturing()
						dismiss()
					}
				}
			}
			.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Words.searchLibrary)
			.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } } }
		}
		.presentationDetents([.medium, .large])
	}
}

/// A page, book or note as one line in a list.
struct Row: View {
	let e: Entry
	@ObservedObject private var store = Store.shared
	var body: some View {
		HStack(spacing: 14) {
			Image(systemName: Kind.of(e.kind).symbol).foregroundStyle(.secondary).frame(width: 24)
			VStack(alignment: .leading, spacing: 2) {
				Text(e.name).lineLimit(2)
				let origin = store.origin(e)
				Text([Kind.of(e.kind).one, origin.isEmpty ? e.topic : origin].compactMap { $0 }.joined(separator: " · "))
					.font(.footnote).foregroundStyle(.secondary).lineLimit(1)
			}
			Spacer(minLength: 0)
			if e.pending { PendingMark().foregroundStyle(.secondary) }
		}
		.contentShape(Rectangle())
	}
}

struct Camera: UIViewControllerRepresentable {
	let onPicture: (Data) -> Void
	@Environment(\.dismiss) private var dismiss
	func makeCoordinator() -> Delegate { Delegate(self) }
	func makeUIViewController(context: Context) -> UIImagePickerController {
		let picker = UIImagePickerController()
		// The simulator has no camera, so it offers the photo library.
		picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
		picker.delegate = context.coordinator
		return picker
	}
	func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
	final class Delegate: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
		let camera: Camera
		init(_ camera: Camera) { self.camera = camera }
		func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
			if let data = (info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95).flatMap(Incoming.small) { camera.onPicture(data) }
			camera.dismiss()
		}
		func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { camera.dismiss() }
	}
}
