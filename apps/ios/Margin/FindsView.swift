import MarginCore
import PhotosUI
import SwiftUI

/// The other side of Margin: things you like, not things you're learning.
struct FindsView: View {
	@ObservedObject private var store = Store.shared
	@Environment(\.horizontalSizeClass) private var size
	@Namespace private var room
	@State private var path: [Place] = []
	@State private var only = ""
	@State private var seed: UInt64 = 0
	var body: some View {
		let all = store.finds(only, store.findText, shuffle: seed)
		NavigationStack(path: $path) {
			ScrollView {
				VStack(spacing: 14) {
					Ribbons(only: $only)
					FindWall(items: all, columns: size == .regular ? 4 : 2) { e in
						Button { path.append(.find(e.id, around: all.map(\.id))) } label: { FindCard(e: e) }
							.buttonStyle(Pressed())
							.matchedTransitionSource(id: e.id, in: room) { $0.clipShape(RoundedRectangle(cornerRadius: 14)) }
					}
					.padding(.horizontal, 16)
				}
				.frame(maxWidth: .infinity)
			}
			.background(Look.gallery)
			.overlay { if all.isEmpty { empty } }
			.navigationTitle(Kind.find.many).navigationBarTitleDisplayMode(.inline)
			.searchable(text: $store.findText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Words.searchFinds)
			.refreshable { await store.sync() }
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					if store.finds.count > 2 {
						Button(Words.shuffle, systemImage: "shuffle") { withAnimation(.spring(duration: 0.5)) { seed = .random(in: 1...(.max)) } }
							.sensoryFeedback(.impact, trigger: seed)
							.contextMenu { Button(Words.newest, systemImage: "clock") { withAnimation { seed = 0 } } }
					}
				}
				ToolbarItem(placement: .topBarTrailing) { SyncStatus() }
			}
			.navigationDestination(for: Place.self) { place in
				switch place {
				case .find(let id, let around): OneFind(id: id, around: around).navigationTransition(.zoom(sourceID: id, in: room))
				case .page(let id, let focus): PageView(id: id, focus: focus)
				case .shelf(let kind): ShelfView(kind: kind)
				case .topic(let name): TopicView(topic: name)
				case .history: History()
				case .trash: TrashView()
				case .settings: SettingsView()
				}
			}
		}
		.environment(\.open, Opener { path.append($0) })
	}
	private var empty: some View {
		ContentUnavailableView {
			Label(Words.noFinds, systemImage: "bookmark")
		} description: {
			Text(store.finds.isEmpty ? "Save anything that makes you say wow. In any app, tap Share, then Margin." : "Try another ribbon or another word.")
		}
	}
	/// A find gives a little under your finger.
	private struct Pressed: ButtonStyle {
		func makeBody(configuration: Configuration) -> some View {
			configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.spring(duration: 0.25), value: configuration.isPressed)
		}
	}
}

struct OneFind: View {
	let id: String
	let around: [String]
	@State private var me = UUID()
	var body: some View {
		FindPage(id: id, around: around).navigationBarTitleDisplayMode(.inline).toolbar(removing: .title)
			.onAppear { Reading.shared.set(me, true) }
			.onDisappear { Reading.shared.set(me, false) }
	}
}

/// Takes the place of the capture bar on this side: the quickest ways to save something you like.
struct FindBar: View {
	@ObservedObject private var store = Store.shared
	@Environment(\.tabViewBottomAccessoryPlacement) private var placement
	let photos: () -> Void
	var body: some View {
		HStack(spacing: 6) {
			Button { store.saving = FindDraft() } label: {
				HStack(spacing: 10) {
					Ribbon().fill(FindType.all[0].color).frame(width: 13, height: 20)
					Text(Words.saveFind).font(.subheadline.weight(.semibold)).lineLimit(1)
					Spacer(minLength: 0)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			if placement != .inline {
				PasteButton(supportedContentTypes: Incoming.moving + Incoming.types) { providers in
					Task {
						if let draft = Incoming.finds(await Incoming.read(providers, clips: true)).first { store.saving = draft } else {
							Toast.show("Nothing to paste", "Copy a link, a picture or some text first.", bad: true)
						}
					}
				}
				.labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(Color(uiColor: .tertiarySystemFill)).foregroundStyle(.primary)
			}
			Button("Photos", systemImage: "photo.on.rectangle", action: photos).labelStyle(.iconOnly).padding(8)
		}
		.padding(.horizontal, 14)
	}
}

/// Lives on the whole screen: a sheet can't open from inside the bar.
struct FromPhotos: ViewModifier {
	@Binding var choosing: Bool
	@State private var picked: PhotosPickerItem?
	func body(content: Content) -> some View {
		content.photosPicker(isPresented: $choosing, selection: $picked, matching: .any(of: [.images, .videos]))
		.onChange(of: picked) { _, item in
			guard let item else { return }
			picked = nil
			Task {
				if let thing = await Photo.load(item) { Store.shared.saving = FindDraft(thing: thing) } else {
					Toast.show("Couldn't open that", Words.notAFind, bad: true)
				}
			}
		}
	}
}

/// Photos hands over recordings as files, so a long one never has to fit in memory.
private struct Photo: Transferable {
	let file: URL
	static var transferRepresentation: some TransferRepresentation {
		FileRepresentation(importedContentType: .movie) { try keep($0.file) }
		FileRepresentation(importedContentType: .gif) { try keep($0.file) }
	}
	private static func keep(_ file: URL) throws -> Photo {
		let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(file.pathExtension)")
		try FileManager.default.copyItem(at: file, to: copy)
		return Photo(file: copy)
	}
	static func load(_ item: PhotosPickerItem) async -> FindDraft.Thing? {
		if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) || $0.conforms(to: .gif) }),
			let clip = try? await item.loadTransferable(type: Photo.self)
		{ return .clip(clip.file) }
		guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
		return Clip.picture(data).map { .picture($0) }
	}
}

struct FindSheet: View {
	let draft: FindDraft
	@State private var picked: PhotosPickerItem?
	var body: some View {
		ScrollView {
			SaveFind(draft: draft, close: { Store.shared.saving = nil }) { use in
				PhotosPicker(selection: $picked, matching: .any(of: [.images, .videos])) { Label("Choose from Photos", systemImage: "photo.on.rectangle") }
					.onChange(of: picked) { _, item in
						if let item { Task { if let thing = await Photo.load(item) { use(thing) } } }
					}
			}
			.padding(22)
		}
		.background(Look.gallery)
		.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
	}
}
