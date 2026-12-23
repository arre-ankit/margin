import MarginCore
import PhotosUI
import SwiftUI

struct PageView: View {
	let id: String
	@State var focus: String?
	@ObservedObject private var store = Store.shared
	@ObservedObject private var merging = Merging.shared
	@Environment(\.dismiss) private var dismiss
	@Environment(\.verticalSizeClass) private var height
	@Environment(\.open) private var open
	@State private var linked: [(entry: Entry, via: String?)] = []
	@State private var related: [Entry] = []
	@State private var linking = false
	@State private var editing = false
	@State private var deleting = false
	@State private var chapter = ""
	/// You asked to see the notes, though it is time to solve this again.
	@State private var shown = false
	@State private var trying = false
	@State private var visit = UUID()
	@State private var playback = Playback()

	var body: some View {
		if let e = store.entry(id) { content(e) } else { ContentUnavailableView("This page was deleted", systemImage: "doc.text.magnifyingglass") }
	}

	private func content(_ e: Entry) -> some View {
		let notes = store.snippets(id)
		return VStack(spacing: 0) {
			if let video = e.meta.youtube {
				VideoPlayer(id: video, playback: playback).aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: height == .compact ? 340 : 740)
					.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).background(.black)
			}
			sheet(e, notes)
		}
		.background(Look.ground)
		.safeAreaInset(edge: .bottom) {
			VStack(spacing: 10) {
				MergeBar()
				Composer(parent: e, playback: e.meta.youtube == nil ? nil : playback) { focus = $0 }
			}
			.animation(.snappy, value: merging.chosen).animation(.snappy, value: merging.gone)
		}
		.toolbar(.hidden, for: .tabBar)
		.onAppear {
			Reading.shared.set(visit, true)
			playback.onPlay = { if let now = store.entry(id), now.watch == "to" { Task { await store.watch(now, "watching") } } }
			playback.onEnd = { if let now = store.entry(id) { Task { await store.watch(now, "done") } } }
		}
		.onDisappear {
			Reading.shared.set(visit, false)
			merging.close()
			playback.pause()
		}
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Menu("More", systemImage: "ellipsis") {
					Button("\(Words.edit)…", systemImage: "pencil") { editing = true }.disabled(e.pending)
					Button(Words.linkSomething, systemImage: "link") { linking = true }.disabled(e.pending)
					Button("Open on the website", systemImage: "safari") { Device.open(store.webURL(id)) }
					Divider()
					Button("\(Words.delete)…", systemImage: "trash", role: .destructive) { deleting = true }
				}
			}
		}
		.sheet(isPresented: $editing) { EditPageSheet(e: e) }
		.sheet(isPresented: $trying) { TrySheet(e: e) }
		.sheet(isPresented: $linking) {
			PagePicker(title: Words.linkTo, canCreate: false, hiding: id) { other in
				Task {
					await store.link(id, other.id)
					await connect()
				}
			}
		}
		.confirmationDialog("Delete “\(e.name)” and everything in it?", isPresented: $deleting, titleVisibility: .visible) {
			Button(Words.moveToTrash, role: .destructive) {
				Task {
					await store.delete(e)
					if store.entry(id) == nil { dismiss() }
				}
			}
		} message: {
			Text("It also leaves the website. You can restore it from the trash for 30 days.")
		}
		.refreshable {
			await store.sync()
			await connect()
		}
		.task(id: e.pending) { if !e.pending { await connect() } }
	}

	private func sheet(_ e: Entry, _ notes: [Entry]) -> some View {
		ScrollViewReader { scroll in
			ScrollView {
				VStack(alignment: .leading, spacing: 40) {
					heading(e, count: notes.count)
					if e.kind == "book" { BookEdge(book: e) { open($0) } }
					if e.kind == "book" { chapters(e) }
					body(e, notes)
					if e.kind == "chapter", let book = store.entry(e.parent_id) { turn(e, in: book) }
					connections(e)
				}
				.frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
				.padding(.horizontal, 22).padding(.vertical, 12)
			}
			.scrollDismissesKeyboard(.interactively)
			.task(id: focus) {
				guard let focus else { return }
				try? await Task.sleep(for: .milliseconds(250))
				withAnimation { scroll.scrollTo(focus, anchor: .center) }
			}
		}
	}

	@ViewBuilder private func body(_ e: Entry, _ notes: [Entry]) -> some View {
		if e.kind == "problem" {
			ProblemTop(e: e)
			if testing(e) {
				VStack(alignment: .leading, spacing: 18) {
					HiddenNotes { withAnimation { shown = true } }
					tryButton
				}
			} else {
				stages(notes)
			}
		} else if let marks = e.meta.chapters, !marks.isEmpty {
			let parts = Videos.outline(inOrder(notes, e.kind), marks)
			ForEach(parts.indices, id: \.self) { i in
				let part = parts[i]
				if let mark = part.mark { MarkRow(mark: mark) { playback.seek(mark.t) }.padding(.bottom, part.notes.isEmpty ? -28 : -14) }
				ForEach(part.notes) { Leaf(e: $0, focused: focus == $0.id, onTime: { playback.seek($0) }, onMerged: { focus = $0 }) }
			}
		} else {
			let onTime: ((Double) -> Void)? = e.kind == "video" ? { playback.seek($0) } : nil
			ForEach(inOrder(notes, e.kind)) { Leaf(e: $0, focused: focus == $0.id, onTime: onTime, onMerged: { focus = $0 }) }
		}
	}

	private func testing(_ e: Entry) -> Bool { !shown && focus == nil && store.isDue(e) }
	private var tryButton: some View { Button(Words.addTry, systemImage: "plus") { trying = true }.buttonStyle(MarkerButton()) }
	private func stages(_ notes: [Entry]) -> some View {
		ForEach(Words.stages, id: \.id) { s in
			let mine = notes.filter { ($0.meta.stage ?? "notes") == s.id }.reversed()
			VStack(alignment: .leading, spacing: 18) {
				Text(s.label).font(.headline)
				if mine.isEmpty { Text(s.id == Problems.stage ? Words.notTried : s.hint).foregroundStyle(.secondary) }
				ForEach(mine) { Leaf(e: $0, focused: focus == $0.id, onMerged: { focus = $0 }) }
				if s.id == Problems.stage { tryButton }
			}
		}
	}

	private func inOrder(_ notes: [Entry], _ kind: String) -> [Entry] { Merge.inOrder(notes, kind) }

	private func heading(_ e: Entry, count: Int) -> some View {
		let live = store.page?.id == id
		// Pages and books show their topics under the name, where you can change them.
		let tagged = e.kind == "note" || e.kind == "book"
		return VStack(alignment: .leading, spacing: 12) {
			if let parent = store.entry(e.parent_id) {
				Button(parent.name) { open(parent) }.font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
			} else {
				Text([Kind.of(e.kind).one, tagged ? nil : e.topic].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
			}
			HStack(alignment: .top, spacing: 18) {
				Text(e.name).font(Look.book(32)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
				if e.kind == "book" {
					Spacer(minLength: 0)
					BookCover(e: e).frame(width: 92)
				}
			}
			let about = [e.meta.author, e.meta.length.map(clock), e.meta.published.map { String($0.prefix(4)) }].compactMap { $0 }.filter { !$0.isEmpty }
			if !about.isEmpty { Text(about.joined(separator: " · ")).foregroundStyle(.secondary) }
			if tagged { TopicTags(e: e) { open.go(.topic($0)) } }
			if e.kind == "video" { WatchPicker(e: e) }
			if e.kind == "problem" { ProblemFacts(e: e, testing: testing(e)) }
			HStack(spacing: 16) {
				Button {
					live ? store.stopCapturing() : store.capture(to: e)
					UIImpactFeedbackGenerator(style: .medium).impactOccurred()
				} label: {
					Label(live ? "Capturing here" : "Capture here", systemImage: live ? "record.circle.fill" : "record.circle")
						.contentTransition(.symbolEffect(.replace))
				}
				.buttonStyle(MarkerButton())
				if let url = e.meta.url.flatMap(Paste.link) { Link(Words.openOriginal, destination: url) }
				if e.file("pdf") != nil || store.entry(e.parent_id)?.file("pdf") != nil { Link(Words.openPdf, destination: store.webURL(id)) }
			}
			.font(.subheadline).padding(.top, 4)
		}
	}

	private func chapters(_ e: Entry) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(Kind.chapter.many).font(.headline).padding(.bottom, 8)
			ForEach(Array(store.chapters(id).enumerated()), id: \.element.id) { i, c in
				Button { open(c) } label: {
					HStack(alignment: .firstTextBaseline, spacing: 14) {
						Text("\(i + 1)").font(.footnote).monospacedDigit().foregroundStyle(.secondary).frame(width: 20, alignment: .trailing)
						Text(c.name).font(Look.book(18, .regular)).multilineTextAlignment(.leading)
						Spacer(minLength: 8)
						if store.page?.id == c.id { Image(systemName: "record.circle").foregroundStyle(.secondary).accessibilityLabel("Capturing here") }
						let n = store.noteCount(c.id)
						if n > 0 { Text("\(n)").font(.footnote).foregroundStyle(.secondary).accessibilityLabel("\(n) notes") }
						Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
					}
					.padding(.vertical, 14).contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.contextMenu { Button("Capture here", systemImage: "record.circle") { store.capture(to: c) } }
				Divider()
			}
			TextField(Words.addChapter, text: $chapter).padding(.vertical, 14).submitLabel(.done)
				.onSubmit {
					let title = chapter.trimmingCharacters(in: .whitespaces)
					guard !title.isEmpty else { return }
					chapter = ""
					Task { await store.make(.chapter, title: title, parent: e) }
				}
		}
	}

	private func turn(_ e: Entry, in book: Entry) -> some View {
		let all = store.chapters(book.id)
		let at = all.firstIndex { $0.id == e.id } ?? 0
		return VStack(alignment: .leading, spacing: 14) {
			Divider()
			if at + 1 < all.count {
				Button { open(all[at + 1]) } label: {
					VStack(alignment: .leading, spacing: 3) {
						Text("Next, \(at + 2) of \(all.count)").font(.footnote).foregroundStyle(.secondary)
						Text(all[at + 1].name).font(Look.book(19, .regular)).multilineTextAlignment(.leading)
					}
					.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
				}
				.buttonStyle(.plain)
			}
		}
	}

	@ViewBuilder private func connections(_ e: Entry) -> some View {
		if !linked.isEmpty || !related.isEmpty {
			VStack(alignment: .leading, spacing: 0) {
				if !linked.isEmpty {
					Text(Words.linked).font(.headline).padding(.bottom, 6)
					ForEach(linked, id: \.entry.id) { row in line(row.entry, Words.unlink) { await store.unlink(row.via ?? id, row.entry.id) } }
				}
				if !related.isEmpty {
					Text(Words.related).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, linked.isEmpty ? 0 : 24)
						.padding(.bottom, 6)
					ForEach(related) { r in line(r, Words.link) { await store.link(id, r.id) } }
				}
			}
		}
	}
	private func line(_ e: Entry, _ verb: String, _ job: @escaping () async -> Void) -> some View {
		VStack(spacing: 0) {
			HStack {
				Button { open(e) } label: { Row(e: e) }.buttonStyle(.plain)
				Button(verb) {
					Task {
						await job()
						await connect()
					}
				}
				.buttonStyle(.borderless).font(.subheadline)
			}
			.padding(.vertical, 12)
			Divider()
		}
	}
	private func connect() async {
		guard let all = try? await store.api.connections(id) else { return }
		linked = all.linked.compactMap { l in store.entry(l.id).map { ($0, l.via) } }
		related = all.related
	}
}

/// One note on a page: where it's from, what was kept, and your own words under it in pen blue.
struct Leaf: View {
	let e: Entry
	let focused: Bool
	var onTime: ((Double) -> Void)?
	let onMerged: (String) -> Void
	@ObservedObject private var store = Store.shared
	@ObservedObject private var merging = Merging.shared
	@State private var showing = false
	private var type: String { e.meta.type ?? "text" }
	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			if store.pdfPage(e) != nil || e.meta.t != nil || e.pending {
				HStack(spacing: 6) {
					if let page = store.pdfPage(e) {
						Link("p. \(page)", destination: URL(string: "?note=\(e.id)", relativeTo: store.webURL(e.parent_id))!.absoluteURL)
							.accessibilityHint("Opens the PDF on the website")
					}
					if let t = e.meta.t { Button(clock(t)) { onTime?(t) }.buttonStyle(.plain).disabled(onTime == nil).accessibilityHint("Plays from here") }
					if e.pending { PendingMark() }
				}
				.font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
			}
			TryLabel(e: e)
			if type == "quote", let shape = e.shape {
				RichText(shape, size: 18, serif: true)
			} else if type == "quote" {
				let key = e.meta.key == true
				Text(e.extra).font(Look.book(key ? 26 : 20, key ? .medium : .regular)).lineSpacing(key ? 4 : 7).textSelection(.enabled)
					.fixedSize(horizontal: false, vertical: true)
			} else if e.isBareTry {
				EmptyView()
			} else if type == "text" {
				RichText(e.body, size: 17)
			} else {
				NoteBody(e: e, large: true, showing: $showing)
			}
			if type != "text" && type != "code" && !e.body.isEmpty { RichText(e.body, size: 16).foregroundStyle(Look.pen) }
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(12)
		.background(focused ? Look.card : .clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
		.contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
		.contentShape(Rectangle())
		.modifier(NoteMenu(e: e, onPage: true, showing: $showing))
		// In the gap below the note, so it never adds a line of its own.
		.overlay(alignment: .bottomTrailing) {
			if merging.chosen == nil { SourceButton(e: e).font(.footnote).padding(12).contentShape(Rectangle()).offset(y: 18).opacity(0.7) }
		}
		.modifier(MergeTarget(e: e, onMerged: onMerged))
		.padding(-12)
		.id(e.id)
	}
}

/// Touch and hold a note for everything you can do with it.
struct NoteMenu: ViewModifier {
	let e: Entry
	/// On its own page a note can be merged with its neighbors.
	var onPage = false
	@Binding var showing: Bool
	@ObservedObject private var store = Store.shared
	@State private var editing = false
	@State private var linking = false
	@State private var deleting = false
	private var beside: Bool { e.meta.type != "text" && e.meta.type != "code" }
	func body(content: Content) -> some View {
		content
			.contextMenu {
				if e.meta.type == "quote" && e.shape == nil {
					Button(Words.keyIdea, systemImage: e.meta.key == true ? "star.slash" : "star") {
						Task { await store.edit(e, ["meta": ["key": e.meta.key != true]]) }
					}
					.disabled(e.pending)
				}
				Button(beside && e.body.isEmpty && e.keptText == nil ? Words.ownWords : Words.edit, systemImage: "pencil") { editing = true }.disabled(e.pending)
				if onPage && Merging.shared.can(e) { Button(Words.mergeWith, systemImage: "arrow.triangle.merge") { Merging.shared.choose(e) } }
				Button("\(Words.link)…", systemImage: "link") { linking = true }.disabled(e.pending)
				let words = [e.extra, e.body].filter { !$0.isEmpty }.joined(separator: "\n\n")
				if !words.isEmpty {
					Button("Copy text", systemImage: "doc.on.doc") { Device.copy(words) }
					ShareLink(item: words)
				}
				Divider()
				Button("\(Words.delete)…", systemImage: "trash", role: .destructive) { deleting = true }
			}
			.accessibilityAction(named: Words.edit) { editing = true }
			.sheet(isPresented: $editing) { EditNoteSheet(e: e) }
			.sheet(isPresented: $linking) {
				PagePicker(title: Words.linkTo, canCreate: false, hiding: e.parent_id) { other in Task { await store.link(e.id, other.id) } }
			}
			.confirmationDialog("Delete this note?", isPresented: $deleting, titleVisibility: .visible) {
				Button(Words.moveToTrash, role: .destructive) { Task { await store.delete(e) } }
			} message: {
				Text("It also leaves the website. You can restore it from the trash for 30 days.")
			}
			.fullScreenCover(isPresented: $showing) { FullScreen(e: e) }
	}
}

struct TrySheet: View {
	let e: Entry
	@Environment(\.dismiss) private var dismiss
	var body: some View {
		NavigationStack {
			ScrollView { TryBox(parent: e) { dismiss() }.padding(20) }
				.background(Look.ground)
				.navigationTitle(Words.addTry).navigationBarTitleDisplayMode(.inline)
				.toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } } }
		}
		.presentationDetents([.medium, .large])
	}
}

struct FullScreen: View {
	let e: Entry
	@Environment(\.dismiss) private var dismiss
	@State private var zoom: CGFloat = 1
	@State private var start: CGFloat = 1
	var body: some View {
		NavigationStack {
			Group {
				if let html = e.meta.html {
					ArtifactView(html: html).ignoresSafeArea(edges: .bottom)
				} else {
					GeometryReader { room in
						ScrollView([.horizontal, .vertical]) {
							Picture(e: e).frame(width: room.size.width * zoom).frame(minWidth: room.size.width, minHeight: room.size.height)
						}
						.gesture(
							MagnifyGesture().onChanged { zoom = min(6, max(1, start * $0.magnification)) }.onEnded { _ in start = zoom }
						)
						.onTapGesture(count: 2) {
							withAnimation { zoom = zoom > 1 ? 1 : 2.5 }
							start = zoom
						}
					}
				}
			}
			.background(Look.ground)
			.navigationTitle(e.name).navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
		}
	}
}

struct EditNoteSheet: View {
	let e: Entry
	@Environment(\.dismiss) private var dismiss
	@State private var kept: String
	@State private var own: String
	@State private var saving = false
	@State private var trouble: String?
	@FocusState private var typing: Bool
	@FocusState private var typingOwn: Bool
	init(e: Entry) {
		self.e = e
		_kept = State(initialValue: e.keptText ?? "")
		_own = State(initialValue: e.body)
	}
	private var isCode: Bool { e.meta.type == "code" }
	private var hasKept: Bool { e.keptText != nil }
	private var isEmpty: Bool { hasKept && kept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 10) {
					if let trouble { Text(trouble).foregroundStyle(.red) }
					if hasKept {
						label(Words.keptText)
						TextField(Words.keptText, text: $kept, axis: .vertical).font(Look.book(18, .regular)).lineSpacing(5).focused($typing).box()
						label(Words.ownWords).padding(.top, 10)
					}
					TextField(Words.ownWords, text: $own, axis: .vertical).lineLimit((hasKept ? 2 : 6)...)
						.font(isCode ? .system(.callout, design: .monospaced) : .body).autocorrectionDisabled(isCode)
						.textInputAutocapitalization(isCode ? .never : .sentences).focused($typingOwn).box()
				}
				.padding(20)
			}
			.background(Look.ground)
			.navigationTitle(hasKept || isCode || e.meta.type == "text" ? Words.edit : Words.ownWords).navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
				ToolbarItem(placement: .confirmationAction) { Button(Words.save, systemImage: "checkmark", action: save).disabled(isEmpty || saving) }
			}
		}
		.presentationDetents([.medium, .large])
		.interactiveDismissDisabled(own != e.body || kept != e.keptText ?? "")
		.onAppear { if hasKept { typing = true } else { typingOwn = true } }
	}
	private func label(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(.secondary) }
	private func save() {
		saving = true
		Task {
			trouble = await Store.shared.save(e, e.changes(kept: kept, own: own))
			saving = false
			if trouble == nil { dismiss() }
		}
	}
}
extension View {
	fileprivate func box() -> some View { padding(14).background(Look.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
}

struct EditPageSheet: View {
	let e: Entry
	private var hasTopic: Bool { e.kind == "video" || e.kind == "problem" }
	@Environment(\.dismiss) private var dismiss
	@State private var name = ""
	@State private var topic = ""
	private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
	var body: some View {
		NavigationStack {
			Form {
				Section(Words.name) { TextField(Words.name, text: $name, axis: .vertical) }
				// Chapters always share their book's topic. Pages and books change theirs on the page itself.
				if hasTopic { TopicSection(topic: $topic) }
			}
			.navigationTitle("\(Words.edit) \(Kind.of(e.kind).one.lowercased())").navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
				ToolbarItem(placement: .confirmationAction) {
					Button(Words.save, systemImage: "checkmark") {
						var fields: [String: Any] = ["title": clean]
						if hasTopic { fields["topic"] = topic }
						Task { await Store.shared.edit(e, fields) }
						dismiss()
					}
					.disabled(clean.isEmpty)
				}
			}
		}
		.presentationDetents([.medium, .large])
		.onAppear {
			name = e.title
			topic = e.topic ?? ""
		}
	}
}

struct TopicSection: View {
	@Binding var topic: String
	@ObservedObject private var store = Store.shared
	var body: some View {
		Section(Words.topic) {
			HStack {
				TextField("Optional", text: $topic)
				Menu("Topics", systemImage: "chevron.up.chevron.down") { ForEach(store.topics, id: \.self) { t in Button(t) { topic = t } } }.labelStyle(.iconOnly)
			}
		}
	}
}

/// Writes to the page you're on. Stays in reach at the bottom, like a message.
struct Composer: View {
	let parent: Entry
	/// The video this page is about, so notes keep the time.
	var playback: Playback?
	let onAdded: (String) -> Void
	@ObservedObject private var store = Store.shared
	@State private var text = ""
	@State private var code = false
	@State private var stage = "notes"
	@State private var choosing = false
	@State private var photos: [PhotosPickerItem] = []
	@State private var camera = false
	@FocusState private var typing: Bool
	private var page: Page { Page(id: parent.id, title: parent.name) }
	private var isProblem: Bool { parent.kind == "problem" }
	private var where_: String? { isProblem ? stage : nil }
	private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			if isProblem && typing {
				Picker("Section", selection: $stage) { ForEach(Words.stages.filter { $0.id != Problems.stage }, id: \.id) { Text($0.label).tag($0.id) } }.pickerStyle(.segmented)
			}
			if let playback { StampLabel(playback: playback).padding(.horizontal, 14).padding(.vertical, 5).glassEffect(.regular, in: .capsule) }
			HStack(alignment: .bottom, spacing: 10) {
				Menu {
					Button("Take a picture", systemImage: "camera") { camera = true }
					Button(Words.picture, systemImage: "photo") { choosing = true }
					Toggle(Words.code, systemImage: "chevron.left.forwardslash.chevron.right", isOn: $code)
				} label: {
					Image(systemName: "plus").font(.title3.weight(.medium)).frame(width: 46, height: 46)
				}
				.glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Add something else")
				HStack(alignment: .bottom, spacing: 6) {
					TextField(code ? Words.code : Words.writeNote, text: $text, axis: .vertical).lineLimit(1...8).focused($typing)
						.font(code ? .system(.callout, design: .monospaced) : .body)
						.autocorrectionDisabled(code).textInputAutocapitalization(code ? .never : .sentences)
						.padding(.vertical, 12)
					if words.isEmpty {
						// Unlike pasting into the field, this keeps tables, lists and pictures.
						PasteButton(supportedContentTypes: Incoming.types) { providers in Task { await paste(providers) } }
							.labelStyle(.iconOnly).buttonBorderShape(.circle).tint(Color(uiColor: .tertiarySystemFill)).padding(.bottom, 5)
					} else {
						Button(Words.save, systemImage: "arrow.up", action: save).labelStyle(.iconOnly).font(.headline)
							.foregroundStyle(Look.onMarker).frame(width: 34, height: 34).background(Look.marker, in: Circle()).padding(.bottom, 6)
					}
				}
				.padding(.leading, 18).padding(.trailing, 7)
				.glassEffect(.regular.interactive(), in: .rect(cornerRadius: 23))
			}
		}
		.padding(.horizontal, 16).padding(.bottom, 8)
		.animation(.snappy, value: words.isEmpty).animation(.snappy, value: typing)
		.photosPicker(isPresented: $choosing, selection: $photos, maxSelectionCount: 10, matching: .images)
		.onChange(of: photos) { _, picked in
			photos = []
			Task {
				for item in picked { if let data = try? await item.loadTransferable(type: Data.self).flatMap(Incoming.small) { await add(picture: data) } }
			}
		}
		.fullScreenCover(isPresented: $camera) { Camera { data in Task { await add(picture: data) } }.ignoresSafeArea() }
		.onAppear { text = store.drafts[parent.id] ?? "" }
		.onChange(of: text) { store.drafts[parent.id] = text.isEmpty ? nil : text }
		.onChange(of: stage) { code = Words.stages.first { $0.id == stage }?.code ?? false }
	}
	private func add(picture: Data) async {
		var capture = Capture(kind: .image, text: "", page: page, stage: where_)
		capture.t = playback?.stamp
		await store.save(capture, image: picture)
		onAdded(capture.id)
	}
	private func paste(_ providers: [NSItemProvider]) async {
		for (capture, picture) in Incoming.captures(await Incoming.read(providers), page: page) {
			var capture = capture
			capture.stage = where_
			capture.t = playback?.stamp
			await store.save(capture, image: picture)
			onAdded(capture.id)
		}
	}
	private func save() {
		var capture: Capture
		if code {
			capture = Capture(kind: .code, text: text.trimmingCharacters(in: .newlines), page: page, stage: where_)
		} else if let link = Paste.link(words) {
			capture = Capture(kind: .link, text: link.host() ?? words, page: page, stage: where_, url: link.absoluteString)
		} else {
			capture = Capture(kind: .text, text: words, page: page, stage: where_)
		}
		capture.t = playback?.stamp
		text = ""
		Task { [capture] in
			await store.save(capture)
			onAdded(capture.id)
		}
	}
}
