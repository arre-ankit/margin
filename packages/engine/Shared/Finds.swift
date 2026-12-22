import AVFoundation
import ImageIO
import MarginCore
import SwiftUI

/// A recording or a GIF, looping without sound, like the thing it was kept for.
struct ClipView: View {
	let e: Entry
	var fills = true
	@Environment(\.accessibilityReduceMotion) private var still
	@State private var file: URL?
	@State private var moving = true
	var body: some View {
		ZStack {
			if let file { Loop(file: file, fills: fills, moving: moving) } else { Look.well }
		}
		.accessibilityLabel(e.name)
		.onAppear { moving = !still }
		.onTapGesture(perform: fills ? nil : { moving.toggle() })
		.task(id: e.files) { file = await Pictures.clip(e) }
	}
}
extension View {
	@ViewBuilder fileprivate func onTapGesture(perform action: (() -> Void)?) -> some View {
		if let action { onTapGesture { action() } } else { self }
	}
}

private struct Loop: PlatformViewRepresentable {
	let file: URL
	let fills: Bool
	let moving: Bool
	#if os(macOS)
		func makeNSView(context: Context) -> Screen { Screen(file, fills) }
		func updateNSView(_ view: Screen, context: Context) { view.play(moving) }
		static func dismantleNSView(_ view: Screen, coordinator: ()) { view.stop() }
	#else
		func makeUIView(context: Context) -> Screen { Screen(file, fills) }
		func updateUIView(_ view: Screen, context: Context) { view.play(moving) }
		static func dismantleUIView(_ view: Screen, coordinator: ()) { view.stop() }
	#endif

	#if os(macOS)
		typealias Base = NSView
	#else
		typealias Base = UIView
	#endif
	final class Screen: Base {
		private let picture = CALayer()
		private let video = AVPlayerLayer()
		private var looper: AVPlayerLooper?
		private var gif: Data?
		private var stopped = false
		private var isMoving = false
		init(_ file: URL, _ fills: Bool) {
			super.init(frame: .zero)
			#if os(macOS)
				wantsLayer = true
				let host = layer!
			#else
				let host = layer
				isUserInteractionEnabled = false
				// Silent clips shouldn't stop your music.
				try? AVAudioSession.sharedInstance().setCategory(.ambient)
			#endif
			host.masksToBounds = true
			picture.contentsGravity = fills ? .resizeAspectFill : .resizeAspect
			video.videoGravity = fills ? .resizeAspectFill : .resizeAspect
			host.addSublayer(picture)
			if Clip.isGIF(file) {
				gif = try? Data(contentsOf: file, options: .mappedIfSafe)
				if let gif, let source = CGImageSourceCreateWithData(gif as CFData, nil) { picture.contents = CGImageSourceCreateImageAtIndex(source, 0, nil) }
			} else {
				let player = AVQueuePlayer()
				player.isMuted = true
				player.preventsDisplaySleepDuringVideoPlayback = false
				looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: file))
				video.player = player
				host.addSublayer(video)
				// Something to see while the recording gets ready.
				Task { [weak self] in self?.picture.contents = await Clip.still(file) }
			}
		}
		required init?(coder: NSCoder) { nil }
		func play(_ on: Bool) {
			guard on != isMoving else { return }
			isMoving = on
			if on { video.player?.play() } else { video.player?.pause() }
			guard on, let gif else { return }
			CGAnimateImageDataWithBlock(gif as CFData, nil) { [weak self] _, frame, stop in
				MainActor.assumeIsolated {
					guard let self, self.isMoving, !self.stopped else { return stop.pointee = true }
					// Otherwise each frame fades into the next.
					CATransaction.begin()
					CATransaction.setDisableActions(true)
					self.picture.contents = frame
					CATransaction.commit()
				}
			}
		}
		func stop() {
			stopped = true
			video.player?.pause()
			looper?.disableLooping()
			video.player = nil
		}
		private func arrange() {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			picture.frame = bounds
			video.frame = bounds
			CATransaction.commit()
		}
		#if os(macOS)
			override func layout() {
				super.layout()
				arrange()
			}
		#else
			override func layoutSubviews() {
				super.layoutSubviews()
				arrange()
			}
		#endif
	}
}

extension Entry {
	/// Its picture or recording, in Margin or still on its way there.
	@MainActor var hasFile: Bool { file("media") != nil || (pending && FileManager.default.fileExists(atPath: Store.shared.outbox.picture(id).path)) }
	@MainActor var isMoving: Bool {
		if let mime = files.first(where: { $0.role == "media" })?.mime { return mime.hasPrefix("video/") || mime == "image/gif" }
		return pending && Clip.moves(Store.shared.outbox.picture(id))
	}
	/// Words you kept, with no page or picture behind them.
	@MainActor var isWords: Bool { !extra.isEmpty && meta.url == nil && !hasFile }
	/// Width over height. A very tall screenshot shows its top, so it doesn't take over the wall.
	fileprivate var shape: CGFloat? {
		guard let size = meta.size, size.count == 2, size[0] > 0, size[1] > 0 else { return nil }
		return max(0.56, size[0] / size[1])
	}
	fileprivate var tall: CGFloat { 0.35 + (shape.map { 1 / $0 } ?? (!files.isEmpty ? 0.6 : extra.isEmpty ? 0.75 : 0.95)) }
	private var skill: String {
		Paste.words(ofSkill: extra).replacingOccurrences(of: #"\A#+ .*\n+"#, with: "", options: .regularExpression)
			.replacingOccurrences(of: "[*`]", with: "", options: .regularExpression)
	}
	fileprivate var glimpse: String { String(skill.prefix(260)) }
}

/// The thing itself, as it looks on the wall.
struct FindFace: View {
	let e: Entry
	var small = false
	var body: some View {
		let type = FindType.of(e.meta.type)
		if e.hasFile {
			Group {
				if small {
					// A small one fills whatever square it is given.
					if e.isMoving { ClipView(e: e) } else { Color.clear.overlay { Picture(e: e, fill: true) }.clipped() }
				} else if e.isMoving {
					ClipView(e: e).aspectRatio(e.shape ?? 4 / 3, contentMode: .fit)
				} else if let shape = e.shape {
					Color.clear.aspectRatio(shape, contentMode: .fit).overlay(alignment: .top) { Picture(e: e, fill: true) }.clipped()
				} else {
					Picture(e: e)
				}
			}
			.overlay {
				if e.meta.url.map(Paste.plays) == true {
					Image(systemName: "play.fill").font(.system(size: small ? 11 : 17)).foregroundStyle(FindType.ink)
						.frame(width: small ? 28 : 46, height: small ? 28 : 46).background(type.color, in: Circle()).accessibilityHidden(true)
				}
			}
		} else if !e.extra.isEmpty {
			VStack(alignment: .leading, spacing: small ? 4 : 10) {
				if !e.title.isEmpty { Text(e.title).font(Look.loud(small ? 12 : 20)).lineLimit(3) }
				Text(e.glimpse).font(.system(size: small ? 7 : 12, design: .monospaced)).lineSpacing(3).foregroundStyle(.secondary).lineLimit(9)
			}
			.padding(small ? 9 : 16).padding(.trailing, small ? 0 : 20)
			.frame(maxWidth: .infinity, maxHeight: small ? .infinity : nil, alignment: .topLeading)
			.background(Look.plate)
		} else {
			Text(e.host ?? type.one).font(Look.loud(small ? 12 : 22)).foregroundStyle(FindType.ink).minimumScaleFactor(0.6)
				.padding(small ? 9 : 16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
				.background(type.color).aspectRatio(small ? 1 : 4 / 3, contentMode: .fit)
		}
	}
}

struct FindCard: View {
	let e: Entry
	@State private var over = false
	var body: some View {
		let type = FindType.of(e.meta.type)
		VStack(alignment: .leading, spacing: 9) {
			FindFace(e: e)
				.accessibilityHidden(true)
				.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
				.overlay(alignment: .topTrailing) {
					Ribbon().fill(e.hasFile || !e.extra.isEmpty ? type.color : FindType.ink)
						.frame(width: 16, height: over ? 42 : 28).padding(.trailing, 14).accessibilityHidden(true)
				}
			VStack(alignment: .leading, spacing: 2) {
				let words = e.body.isEmpty ? (e.title.isEmpty ? e.host ?? "" : e.title) : e.body
				if !words.isEmpty { Text(words).font(.subheadline.weight(.semibold)).lineLimit(3).multilineTextAlignment(.leading) }
				HStack(spacing: 5) {
					Text([type.one, e.host].compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
					if e.pending { PendingMark() }
				}
				.font(.caption).foregroundStyle(.secondary)
			}
			.padding(.horizontal, 2)
		}
		.contentShape(Rectangle())
		.onHover { on in withAnimation(.spring(duration: 0.35, bounce: 0.45)) { over = on } }
	}
}

/// Bookmarks hanging out of the top of the page. The one you're on hangs lower.
struct Ribbons: View {
	@Binding var only: String
	var body: some View {
		ScrollView(.horizontal) {
			HStack(alignment: .top, spacing: 5) {
				ribbon("", Words.all, .primary, Look.gallery)
				ForEach(FindType.all) { ribbon($0.id, $0.many, $0.color, FindType.ink) }
			}
			.padding(.horizontal, 16)
		}
		.scrollIndicators(.hidden)
		.frame(height: 66, alignment: .top)
		.sensoryFeedback(.selection, trigger: only)
	}
	private func ribbon(_ id: String, _ name: String, _ color: Color, _ ink: Color) -> some View {
		let on = only == id
		return Button { withAnimation(.spring(duration: 0.4, bounce: 0.45)) { only = id } } label: {
			Text(name).font(.footnote.weight(.bold)).foregroundStyle(ink)
				.padding(.horizontal, 13).padding(.bottom, 15).frame(height: on ? 64 : 44, alignment: .bottom)
				.background(color, in: Ribbon())
				.contentShape(Rectangle())
		}
		.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
	}
}

/// Every find you're looking for, in even columns.
struct FindWall<Tile: View>: View {
	let items: [Entry]
	let columns: Int
	var gap: CGFloat = 14
	@ViewBuilder let tile: (Entry) -> Tile
	var body: some View {
		HStack(alignment: .top, spacing: gap) {
			ForEach(Array(sorted.enumerated()), id: \.offset) { _, column in
				LazyVStack(spacing: gap + 8) { ForEach(column, content: tile) }
			}
		}
	}
	private var sorted: [[Entry]] {
		var all = [[Entry]](repeating: [], count: max(1, columns))
		var heights = [CGFloat](repeating: 0, count: all.count)
		for e in items {
			let low = heights.indices.min { heights[$0] < heights[$1] - 0.01 }!
			all[low].append(e)
			heights[low] += e.tall
		}
		return all
	}
}

extension Store {
	/// The finds to show: of one kind, that match some words, in the order they came or shuffled.
	func finds(_ only: String, _ text: String, shuffle seed: UInt64 = 0) -> [Entry] {
		let some = search(text, in: finds).filter { only.isEmpty || FindType.of($0.meta.type).id == only }
		guard seed > 0 else { return some }
		func place(_ e: Entry) -> UInt64 { e.id.utf8.reduce(seed) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } }
		return some.sorted { place($0) < place($1) }
	}
}

/// One find: the thing itself, big, and what you like about it.
struct FindPage: View {
	@State var id: String
	/// The finds around it, in the order they were shown.
	var around: [String] = []
	@ObservedObject private var store = Store.shared
	@Environment(\.dismiss) private var dismiss
	@State private var name = ""
	@State private var why = ""
	/// What the two fields were filled with, to tell your changes from ones that arrive.
	@State private var given: Entry?
	@State private var near: [Entry] = []
	@State private var linked: [Entry] = []
	@State private var deleting = false
	@State private var linking = false
	@State private var playback = Playback()
	@FocusState private var typing: Bool

	var body: some View {
		if let e = store.entry(id) { page(e) } else { ContentUnavailableView("This find was deleted", systemImage: "bookmark.slash") }
	}
	private func page(_ e: Entry) -> some View {
		GeometryReader { room in
			if room.size.width > 760 {
				HStack(spacing: 0) {
					stage(e, room.size.height - 48).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.well)
					ScrollView { about(e).padding(24) }.frame(width: 364)
				}
			} else {
				ScrollView {
					stage(e, room.size.height * 0.62).frame(maxWidth: .infinity)
					about(e).padding(20)
				}
				#if os(iOS)
					.scrollDismissesKeyboard(.interactively)
				#endif
			}
		}
		.background(Look.gallery)
		.navigationTitle(e.name)
		.onAppear { fill(e) }
		.onChange(of: e) { if given.map(isMine) != true { fill(e) } }
		.onChange(of: typing) { if !typing { save() } }
		.onDisappear {
			save()
			playback.pause()
		}
		.task(id: [id, "\(e.pending)"]) {
			guard !e.pending, let found = try? await store.api.connections(id) else { return }
			near = found.related.filter(\.isFind)
			linked = found.linked.compactMap { store.entry($0.id) }
		}
		.confirmationDialog("Delete “\(e.name)”?", isPresented: $deleting, titleVisibility: .visible) {
			Button(Words.moveToTrash, role: .destructive) {
				Task {
					given = nil
					await store.delete(e)
					if store.entry(id) == nil { dismiss() }
				}
			}
		} message: {
			Text("You can restore it from the trash for 30 days.")
		}
		.toolbar {
			ToolbarItemGroup {
				if around.count > 1 {
					Button(Words.previous, systemImage: "chevron.left") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option]).disabled(at.map { $0 == 0 } ?? true)
					Button(Words.next, systemImage: "chevron.right") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option]).disabled(at.map { $0 == around.count - 1 } ?? true)
				}
				Menu("More", systemImage: "ellipsis") {
					if e.isWords { Button("Copy text", systemImage: "doc.on.doc") { Device.copy(e.extra) } }
					if e.meta.type == "skill", let command = e.meta.url.flatMap(Paste.install) { Button(Words.copyInstall, systemImage: "terminal") { Device.copy(command) } }
					Button(Words.linkSomething, systemImage: "link") { linking = true }.disabled(e.pending)
					Button("Open on the website", systemImage: "safari") { Device.open(store.webURL(id)) }
					Divider()
					Button("\(Words.delete)…", systemImage: "trash", role: .destructive) { deleting = true }
				}
			}
		}
		.sheet(isPresented: $linking) {
			PagePick(id: id) { other in
				Task {
					await store.link(id, other.id)
					linked.append(other)
				}
			}
		}
	}

	private var at: Int? { around.firstIndex(of: id) }
	private func step(_ by: Int) { if let at, around.indices.contains(at + by) { go(around[at + by]) } }
	private func go(_ other: String) {
		save()
		playback.pause()
		(near, linked) = ([], [])
		id = other
		if let e = store.entry(other) { fill(e) }
	}
	private func fill(_ e: Entry) {
		given = e
		name = e.title
		why = e.body
	}
	private func isMine(_ given: Entry) -> Bool { name != given.title || why != given.body }
	private func save() {
		guard let old = given, isMine(old), !old.pending else { return }
		var fields: [String: Any] = [:]
		if name != old.title { fields["title"] = name }
		if why != old.body { fields["body"] = why }
		var new = old
		(new.title, new.body) = (name, why)
		given = new
		Task { await store.edit(old, fields) }
	}

	@ViewBuilder private func stage(_ e: Entry, _ height: CGFloat) -> some View {
		let shape = e.meta.size.flatMap { $0.count == 2 && $0[1] > 0 ? $0[0] / $0[1] : nil }
		if let video = e.meta.url.flatMap(Paste.youtube) {
			VideoPlayer(id: video, playback: playback).id(video).aspectRatio(16 / 9, contentMode: .fit).background(.black)
		} else if e.hasFile {
			if e.isMoving {
				ClipView(e: e, fills: false).id(e.id).aspectRatio(shape ?? 4 / 3, contentMode: .fit).frame(maxHeight: height)
			} else {
				Picture(e: e).id(e.id).frame(maxHeight: height)
			}
		} else if !e.extra.isEmpty {
			ScrollView { RichText(Paste.words(ofSkill: e.extra), size: 15).textSelection(.enabled).padding(22).frame(maxWidth: 680, alignment: .leading) }
				.frame(maxHeight: height).fixedSize(horizontal: false, vertical: true)
				.background(Look.plate)
		} else {
			FindFace(e: e).frame(maxWidth: 520)
		}
	}

	private func about(_ e: Entry) -> some View {
		VStack(alignment: .leading, spacing: 26) {
			VStack(alignment: .leading, spacing: 6) {
				TextField(Words.name, text: $name, prompt: Text(e.host ?? Words.name), axis: .vertical).font(Look.loud(25)).focused($typing)
				HStack(spacing: 6) {
					Text(e.date.formatted(.dateTime.day().month().year()))
					if let url = e.meta.url.flatMap(Paste.link) {
						Text("·")
						Link("\(e.host ?? Words.openOriginal) ↗", destination: url)
					}
				}
				.font(.footnote).foregroundStyle(.secondary)
				SourceLabel(e: e)
			}
			VStack(alignment: .leading, spacing: 6) {
				Text(Words.whatILike).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
				TextField(Words.whatILike, text: $why, prompt: Text(Words.whyLike), axis: .vertical).font(.title3.weight(.medium)).focused($typing)
			}
			FindTypes(type: Binding(get: { FindType.of(e.meta.type).id }, set: { new in Task { await store.edit(e, ["meta": ["type": new]]) } })).disabled(e.pending)
			if !near.isEmpty {
				VStack(alignment: .leading, spacing: 8) {
					Text(Words.sameFeeling).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
					LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
						ForEach(near) { n in
							Button { go(n.id) } label: {
								Color.clear.aspectRatio(1, contentMode: .fit).overlay { FindFace(e: n, small: true) }
									.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
							}
							.buttonStyle(.plain).accessibilityLabel(n.body.isEmpty ? n.name : n.body)
						}
					}
				}
			}
			if !linked.isEmpty {
				VStack(alignment: .leading, spacing: 8) {
					Text(Words.linked).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
					ForEach(linked) { l in
						LinkedRow(e: l) {
							Task {
								await store.unlink(id, l.id)
								linked.removeAll { $0.id == l.id }
							}
						}
					}
				}
			}
		}
		.textFieldStyle(.plain)
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}

/// Asks what you're saving, then the one question that matters. You can skip it.
struct SaveFind<Sources: View>: View {
	@State var draft: FindDraft
	let close: () -> Void
	/// The ways to get something in, which differ on each device.
	@ViewBuilder let sources: (@escaping (FindDraft.Thing) -> Void) -> Sources
	@State private var text = ""
	@State private var why = ""
	@State private var picked: String?
	@State private var busy = false
	@State private var trouble = ""
	@FocusState private var typing: Bool
	#if os(iOS)
		private let preview: CGFloat = 180
	#else
		private let preview: CGFloat = 240
	#endif
	private var thing: FindDraft.Thing? { draft.thing ?? FindDraft.text(text) }
	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			Text(Words.saveFind).font(Look.loud(22))
			switch draft.thing {
			case .picture(let data):
				if let image = PlatformImage(data: data) { Image(platform: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: preview).background(Look.well).clipShape(RoundedRectangle(cornerRadius: 12)) }
			case .clip(let file): Loop(file: file, fills: false, moving: true).frame(height: preview).frame(maxWidth: .infinity).background(Look.well).clipShape(RoundedRectangle(cornerRadius: 12))
			case .link(let words), .words(let words): Text(words).font(.callout).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading).padding(14).background(Look.well, in: RoundedRectangle(cornerRadius: 12))
			case nil:
				TextField(Words.findField, text: $text, axis: .vertical).lineLimit(2...6).padding(14).background(Look.well, in: RoundedRectangle(cornerRadius: 12))
				if text.isEmpty { sources { new in draft.thing = new } }
			}
			if thing != nil {
				FindTypes(type: Binding(get: { picked ?? FindDraft.type(thing) ?? "" }, set: { picked = $0 }))
				if picked == nil && FindDraft.type(thing) == nil { Text(Words.sorts).font(.footnote).foregroundStyle(.secondary) }
				TextField(Words.whyLike, text: $why).font(.title3).focused($typing).onSubmit(save)
					.padding(14).background(Look.well, in: RoundedRectangle(cornerRadius: 12))
			}
			if !trouble.isEmpty { Text(trouble).foregroundStyle(.red) }
			HStack {
				Spacer()
				Button(Words.cancel, action: close).keyboardShortcut(.cancelAction)
				Button(busy ? "Saving…" : Words.save, action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(thing == nil || busy)
			}
		}
		.textFieldStyle(.plain)
		.onAppear { if draft.thing != nil { typing = true } }
		.onChange(of: draft.thing == nil) { typing = true }
	}
	private func save() {
		guard let thing, !busy else { return }
		busy = true
		Task {
			do {
				try await FindDraft.save(thing, type: picked ?? FindDraft.type(thing), why: why, source: draft.source, to: Store.shared.outbox)
				close()
				Toast.show("Saved to \(Kind.find.many)", why.isEmpty ? (picked ?? FindDraft.type(thing)).map { FindType.of($0).many } ?? Words.sorts : why)
				await Store.shared.refresh()
				// Margin is fetching the link's name and picture. Look again once it has had time to.
				if case .link = thing {
					try? await Task.sleep(for: .seconds(4))
					await Store.shared.sync()
				}
			} catch {
				trouble = error.localizedDescription
				busy = false
			}
		}
	}
}

/// Each app has its own way to choose a page.
private struct PagePick: View {
	let id: String
	let onPick: (Entry) -> Void
	@Environment(\.dismiss) private var dismiss
	var body: some View {
		#if os(macOS)
			QuickPicker(prompt: Words.linkTo, canCreate: false, hiding: id, close: { dismiss() }, onPick: onPick)
		#else
			PagePicker(title: Words.linkTo, canCreate: false, hiding: id, onPick: onPick)
		#endif
	}
}

private struct LinkedRow: View {
	let e: Entry
	let remove: () -> Void
	#if os(iOS)
		@Environment(\.open) private var open
	#endif
	var body: some View {
		HStack {
			Button {
				#if os(macOS)
					Store.shared.open(e)
				#else
					open(e)
				#endif
			} label: {
				Label(e.name, systemImage: Kind.of(e.kind).symbol).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			Button(Words.unlink, systemImage: "xmark", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
		}
		.padding(.vertical, 4)
	}
}

/// In a search of your notes: finds match too, on their own side.
struct AlsoInFinds: View {
	let text: String
	@ObservedObject private var store = Store.shared
	var body: some View {
		let n = text.isEmpty || !Profile.hasFinds ? 0 : store.search(text, in: store.finds).count
		if n > 0 {
			Button {
				store.findText = text
				store.go(.finds(""))
			} label: {
				HStack(spacing: 10) {
					Ribbon().fill(FindType.all[0].color).frame(width: 11, height: 17)
					Text("\(n) \(n == 1 ? Kind.find.one : Kind.find.many)").fontWeight(.semibold)
					Image(systemName: "arrow.right").font(.footnote).foregroundStyle(.secondary)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
		}
	}
}
