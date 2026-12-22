import AppKit
import MarginCore
import SwiftUI
import UniformTypeIdentifiers

/// The other side of Margin: things you like. Drop or paste anything onto it.
struct FindsView: View {
	let only: String
	@ObservedObject private var store = Store.shared
	@State private var seed: UInt64 = 0
	@State private var dropping = false
	@FocusState private var searching: Bool
	@FocusState private var here: Bool
	var body: some View {
		let all = store.finds(only, store.findText, shuffle: seed)
		GeometryReader { room in
			ScrollView {
				VStack(alignment: .leading, spacing: 22) {
					TextField("Search", text: $store.findText, prompt: Text(Words.searchFinds)).textFieldStyle(.plain).font(Look.loud(26))
						.focused($searching).onExitCommand { store.findText = "" }
					FindWall(items: all, columns: max(1, Int((room.size.width - 40) / 250)), gap: 18) { e in
						Button {
							store.wall = all.map(\.id)
							store.open(e)
						} label: {
							FindCard(e: e)
						}
						.buttonStyle(.plain)
					}
				}
				.padding(.horizontal, 28).padding(.vertical, 20)
			}
		}
		.background(Look.gallery)
		.overlay { if all.isEmpty { empty } }
		.overlay { if dropping { drop } }
		.navigationTitle(only.isEmpty ? Kind.find.many : FindType.of(only).many)
		.toolbar {
			if store.finds.count > 2 {
				ToolbarItem {
					Button(Words.shuffle, systemImage: "shuffle") { withAnimation(.spring(duration: 0.5)) { seed = .random(in: 1...(.max)) } }
						.help(Words.shuffle).contextMenu { Button(Words.newest) { withAnimation { seed = 0 } } }
				}
			}
		}
		.focusable().focusEffectDisabled().focused($here)
		.onAppear { here = true }
		.onChange(of: store.searching) { searching = true }
		.onPasteCommand(of: Found.types) { _ in take(.general) }
		.onDrop(of: Found.types, isTargeted: $dropping) { _ in take(NSPasteboard(name: .drag)) }
	}
	@discardableResult private func take(_ board: NSPasteboard) -> Bool {
		guard let thing = Found.read(board) else {
			Toast.show("Couldn't save that", "Try a link, a picture, a video or some text.", bad: true)
			return false
		}
		store.saving = FindDraft(thing: thing)
		return true
	}
	private var empty: some View {
		ContentUnavailableView {
			Label(Words.noFinds, systemImage: "bookmark")
		} description: {
			Text(
				store.finds.isEmpty
					? "Save anything that makes you say wow. Drop it here, paste it, or press \(store.shortcuts[.find]?.label ?? "") in any app to grab a piece of the screen."
					: "Try another ribbon or another word.")
		}
	}
	private var drop: some View {
		ZStack(alignment: .top) {
			Look.gallery.opacity(0.88)
			Ribbon().fill(FindType.all[0].color).frame(width: 74, height: 150)
			Text(Words.dropFind).font(Look.loud(28)).frame(maxHeight: .infinity)
		}
		.allowsHitTesting(false).transition(.opacity)
	}
}

/// Works out what was dropped or copied.
enum Found {
	static let types: [UTType] = [.fileURL, .gif, .image, .url, .plainText]
	static func read(_ board: NSPasteboard) -> FindDraft.Thing? {
		let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
		if let file = files?.first { return read(file) }
		if let gif = board.data(forType: .init(UTType.gif.identifier)) {
			let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
			return (try? gif.write(to: file)) == nil ? nil : .clip(file)
		}
		if let data = board.data(forType: .png) ?? board.data(forType: .init(UTType.jpeg.identifier)) ?? board.data(forType: .tiff), let picture = Clip.picture(data) {
			return .picture(picture)
		}
		return (board.string(forType: .URL) ?? board.string(forType: .string)).flatMap(FindDraft.text)
	}
	static func read(_ file: URL) -> FindDraft.Thing? {
		guard let type = UTType(filenameExtension: file.pathExtension) else { return nil }
		if type.conforms(to: .gif) || type.conforms(to: .movie) { return .clip(file) }
		if type.conforms(to: .image) { return (try? Data(contentsOf: file)).flatMap(Clip.picture).map { .picture($0) } }
		// Skills are text files.
		if type.conforms(to: .text), let text = try? String(contentsOf: file, encoding: .utf8), text.count < 200_000 { return .words(text) }
		return nil
	}
}

/// In the window, and in a small panel over other apps.
struct FindSheet: View {
	let draft: FindDraft
	let close: () -> Void
	var body: some View {
		SaveFind(draft: draft, close: close) { use in
			Button(Words.chooseFile) {
				let panel = NSOpenPanel()
				panel.allowedContentTypes = [.image, .movie, .text]
				if panel.runModal() == .OK, let file = panel.url, let thing = Found.read(file) { use(thing) }
			}
		}
		.padding(24).frame(width: 480).background(Look.gallery)
	}
}
