import MarginCore
import SwiftUI

struct PageView: View {
	let id: String
	@ObservedObject private var store = Store.shared
	@ObservedObject private var merging = Merging.shared
	@Environment(\.dismiss) private var dismiss
	@State private var linked: [(entry: Entry, via: String?)] = []
	@State private var related: [Entry] = []
	@State private var linking = false
	@State private var editing = false
	@State private var deleting = false
	@State private var chapter = ""
	/// You asked to see the notes, though it is time to solve this again.
	@State private var shown = false
	@State private var dropping = false
	@State private var playback = Playback()

	var body: some View {
		if let e = store.entry(id) {
			content(e)
		} else {
			ContentUnavailableView("This page was deleted", systemImage: "doc.text.magnifyingglass")
		}
	}

	private func content(_ e: Entry) -> some View {
		let notes = store.snippets(id)
		return GeometryReader { window in
		// The video sits beside its notes, or above them in a narrow window.
		let split = window.size.width > 900
		let layout = split ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
		layout {
		if let video = e.meta.youtube {
			VStack(alignment: .leading, spacing: 8) {
				VideoPlayer(id: video, playback: playback).aspectRatio(16 / 9, contentMode: .fit).background(.black).clipShape(RoundedRectangle(cornerRadius: 12))
				StampLabel(playback: playback)
			}
			.padding([.leading, .top], 24).padding(.trailing, split ? 0 : 24)
			.frame(width: split ? window.size.width * 0.54 : nil).frame(maxHeight: split ? nil : window.size.height * 0.45)
		}
		column(e, notes)
		}
		}
		.onAppear {
			playback.onPlay = { if let now = store.entry(id), now.watch == "to" { Task { await store.watch(now, "watching") } } }
			playback.onEnd = { if let now = store.entry(id) { Task { await store.watch(now, "done") } } }
		}
		.onDisappear {
			playback.pause()
			merging.close()
		}
		.background(Look.ground)
		.overlay(alignment: .bottom) { MergeBar().padding(.bottom, 20).animation(.snappy, value: merging.chosen).animation(.snappy, value: merging.gone) }
		.overlay { if dropping { RoundedRectangle(cornerRadius: 12).stroke(Look.marker, lineWidth: 4).padding(6).allowsHitTesting(false) } }
		.dropDestination(for: URL.self) { urls, _ in
			urls.filter(\.isFileURL).forEach { Composer.add(picture: $0, to: Page(id: e.id, title: e.name)) }
			return !urls.isEmpty
		} isTargeted: { dropping = $0 }
		.navigationTitle(e.name)
		.modifier(MainToolbar())
		.toolbar {
			ToolbarItem {
				Menu("More", systemImage: "ellipsis") {
					Button("Open on the website", systemImage: "safari") { NSWorkspace.shared.open(store.webURL(id)) }
					Button("\(Words.edit)…", systemImage: "pencil") { editing = true }.disabled(e.pending)
					Divider()
					Button("\(Words.delete)…", systemImage: "trash", role: .destructive) { deleting = true }
				}
			}
		}
		.sheet(isPresented: $editing) { EditSheet(e: e) }
		.confirmationDialog("Delete “\(e.name)” and everything in it?", isPresented: $deleting) {
			Button(Words.moveToTrash, role: .destructive) { Task { await store.delete(e) } }
		} message: {
			Text("It also leaves the website. You can restore it from the trash for 30 days.")
		}
		.sheet(isPresented: $linking) {
			QuickPicker(prompt: Words.linkTo, canCreate: false, hiding: id, close: { linking = false }) { other in
				Task {
					await store.link(id, other.id)
					await connect()
				}
			}
		}
		.task(id: e.pending) { if !e.pending { await connect() } }
	}

	private func column(_ e: Entry, _ notes: [Entry]) -> some View {
		GeometryReader { room in
		// With space, your words sit beside a highlight; without it, they go underneath.
		let wide = room.size.width > 940
		let inset: CGFloat = wide ? LeafView.margin : 0
		ScrollViewReader { scroll in
			ScrollView {
				VStack(alignment: .leading, spacing: 36) {
					heading(e).padding(.leading, inset)
					if e.kind == "book" { BookEdge(book: e, open: store.open).padding(.leading, inset) }
					if e.kind == "book" { chapters(e).padding(.leading, inset) }
					body(e, notes, wide)
					if let parent = store.entry(e.parent_id), e.kind == "chapter" { turn(e, in: parent).padding(.leading, inset) }
					connections(e).padding(.leading, inset)
				}
				.frame(maxWidth: 1040).frame(maxWidth: .infinity)
				.padding(.horizontal, 28).padding(.vertical, 24)
			}
			.onAppear { if let focus = store.focus { scroll.scrollTo(focus, anchor: .center) } }
			.onChange(of: store.focus) { if let focus = store.focus { withAnimation { scroll.scrollTo(focus, anchor: .center) } } }
		}
		}
	}

	@ViewBuilder private func body(_ e: Entry, _ notes: [Entry], _ wide: Bool) -> some View {
		let inset: CGFloat = wide ? LeafView.margin : 0
		let beside: CGFloat = wide ? LeafView.beside : 0
		if e.kind == "problem" {
			ProblemTop(e: e).padding(.leading, inset).padding(.trailing, beside)
			if testing(e) {
				VStack(alignment: .leading, spacing: 16) {
					HiddenNotes { shown = true }
					TryBox(parent: e).padding(14).card()
				}
				.padding(.leading, inset).padding(.trailing, beside)
			} else {
				stages(e, notes, wide)
			}
		} else if e.kind == "video" {
			// While a video plays you write as you go, so writing comes first here.
			Composer(parent: e, playback: playback).card()
				.padding(.leading, inset).padding(.trailing, beside)
			VStack(alignment: .leading, spacing: 11) {
				let parts = Videos.outline(inOrder(notes, e.kind), e.meta.chapters ?? [])
				ForEach(parts.indices, id: \.self) { i in
					let part = parts[i]
					if let mark = part.mark { MarkRow(mark: mark) { playback.seek(mark.t) }.padding(.leading, inset) }
					ForEach(part.notes) { LeafView(e: $0, wide: wide, onTime: { playback.seek($0) }).padding(.bottom, 20) }
				}
			}
		} else {
			VStack(alignment: .leading, spacing: 34) {
				ForEach(inOrder(notes, e.kind)) { LeafView(e: $0, wide: wide) }
				Composer(parent: e).card()
					.padding(.leading, inset).padding(.trailing, beside)
			}
		}
	}

	private func testing(_ e: Entry) -> Bool { !shown && store.focus == nil && store.isDue(e) }
	private func stages(_ e: Entry, _ notes: [Entry], _ wide: Bool) -> some View {
		let inset: CGFloat = wide ? LeafView.margin : 0
		let beside: CGFloat = wide ? LeafView.beside : 0
		return ForEach(Words.stages, id: \.id) { s in
			VStack(alignment: .leading, spacing: 16) {
				Text(s.label).font(.headline).padding(.leading, inset)
				ForEach(notes.filter { ($0.meta.stage ?? "notes") == s.id }.reversed()) { LeafView(e: $0, wide: wide) }
				Group {
					if s.id == Problems.stage {
						TryBox(parent: e).padding(14)
					} else {
						Composer(parent: e, prompt: s.hint, stage: s.id, startsAsCode: s.code)
					}
				}
				.card().padding(.leading, inset).padding(.trailing, beside)
			}
		}
	}

	private func inOrder(_ notes: [Entry], _ kind: String) -> [Entry] { Merge.inOrder(notes, kind) }

	/// The chapters either side.
	private func turn(_ e: Entry, in book: Entry) -> some View {
		let all = store.chapters(book.id)
		let at = all.firstIndex { $0.id == e.id } ?? 0
		return VStack(spacing: 14) {
			Divider()
			HStack(alignment: .firstTextBaseline, spacing: 20) {
				Group {
					if at > 0 { Button("← \(all[at - 1].name)") { swap(to: all[at - 1]) } } else { Text("") }
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				Text("\(at + 1) of \(all.count)").font(.system(size: 12)).foregroundStyle(.secondary)
				Group {
					if at + 1 < all.count { Button("\(all[at + 1].name) →") { swap(to: all[at + 1]) } } else { Text("") }
				}
				.frame(maxWidth: .infinity, alignment: .trailing)
			}
			.font(Look.book(15, .regular)).buttonStyle(.plain)
		}
	}
	/// Turning a page shouldn't pile up pages behind the Back button.
	private func swap(to e: Entry) {
		store.focus = nil
		if store.path.isEmpty { store.open(e) } else { store.path[store.path.count - 1] = e.id }
	}

	private func heading(_ e: Entry) -> some View {
		let live = store.page?.id == id
		// Pages and books show their topics under the name, where you can change them.
		let tagged = e.kind == "note" || e.kind == "book"
		return HStack(alignment: .bottom, spacing: 32) {
			if e.kind == "book" { BookCover(e: e).frame(width: 150) }
			VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 6) {
				if let parent = store.entry(e.parent_id) {
					Button(parent.name) { store.open(parent) }.buttonStyle(.plain)
				} else {
					Text(Kind.of(e.kind).one)
					if let topic = e.topic, !tagged {
						Text("·")
						Button(topic) { store.go(.topic(topic)) }.buttonStyle(.plain)
					}
				}
				if e.pending { PendingMark() }
			}
			.font(.system(size: 13)).foregroundStyle(.secondary)
			Text(e.name).font(Look.book(34)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
			HStack(spacing: 14) {
				Button {
					live ? store.stopCapturing() : store.capture(to: e)
				} label: {
					Label(live ? "Capturing here" : "Capture here", systemImage: live ? "record.circle.fill" : "record.circle")
				}
				.buttonStyle(MarkerButton())
				.help(live ? "Stop saving captures here" : "Save everything you highlight or screenshot here")
				let about = [e.meta.author, e.meta.length.map(clock), e.meta.published.map { String($0.prefix(4)) }].compactMap { $0 }.filter { !$0.isEmpty }
				if !about.isEmpty { Text(about.joined(separator: " · ")).foregroundStyle(.secondary) }
				if let url = e.meta.url.flatMap(Paste.link) { Link(Words.openOriginal, destination: url) }
				if e.file("pdf") != nil || store.entry(e.parent_id)?.file("pdf") != nil {
					Link("Read PDF on the website", destination: store.webURL(id))
				}
			}
			.font(.system(size: 13))
			if e.kind == "video" { WatchPicker(e: e) }
			if e.kind == "problem" { ProblemFacts(e: e, testing: testing(e)).font(.system(size: 13)) }
			if live {
				Text(
					"Select text in any app and press \(store.shortcuts[.text]?.label ?? ""), or \(store.shortcuts[.shot]?.label ?? "") for a screenshot."
				)
				.font(.system(size: 13)).foregroundStyle(.secondary)
			}
			if tagged { TopicTags(e: e) { store.go(.topic($0)) } }
			}
		}
	}

	private func chapters(_ e: Entry) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(Kind.chapter.many).font(.headline).padding(.bottom, 6)
			ForEach(store.chapters(id)) { c in
				Button { store.open(c) } label: {
					HStack(alignment: .firstTextBaseline) {
						Text(c.name).font(Look.book(16, .regular))
						Spacer()
						if store.page?.id == c.id { Image(systemName: "record.circle").accessibilityLabel("Capturing here") }
						if c.pending { PendingMark() }
						let n = store.noteCount(c.id)
						if n > 0 { Text(n == 1 ? "1 note" : "\(n) notes").font(.system(size: 12)).foregroundStyle(.secondary) }
					}
					.padding(.vertical, 10).contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.contextMenu { Button("Capture here") { store.capture(to: c) } }
				Divider()
			}
			TextField(Words.addChapter, text: $chapter).textFieldStyle(.plain).padding(.vertical, 10)
				.onSubmit {
					let title = chapter.trimmingCharacters(in: .whitespaces)
					guard !title.isEmpty else { return }
					chapter = ""
					Task { await store.make(.chapter, title: title, parent: e) }
				}
		}
	}

	private func connections(_ e: Entry) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack {
				Text(Words.linked).font(.headline)
				Spacer()
				Button(Words.linkSomething) { linking = true }.disabled(e.pending)
			}
			.padding(.bottom, 6)
			if linked.isEmpty { Text(Words.nothingLinked).foregroundStyle(.secondary).padding(.vertical, 6) }
			ForEach(linked, id: \.entry.id) { row in
				line(row.entry, Words.unlink) { await store.unlink(row.via ?? id, row.entry.id) }
			}
			if !related.isEmpty {
				Text(Words.related).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 20)
				ForEach(related) { r in line(r, Words.link) { await store.link(id, r.id) } }
			}
		}
	}
	private func line(_ e: Entry, _ verb: String, _ job: @escaping () async -> Void) -> some View {
		VStack(spacing: 0) {
			HStack {
				Button { store.open(e) } label: {
					VStack(alignment: .leading, spacing: 1) {
						Text(e.name).lineLimit(2).multilineTextAlignment(.leading)
						let origin = store.origin(e)
						Text([Kind.of(e.kind).one, origin.isEmpty ? e.topic : origin].compactMap { $0 }.joined(separator: " · "))
							.font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
					}
					.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				Button(verb) {
					Task {
						await job()
						await connect()
					}
				}
				.buttonStyle(.borderless)
			}
			.padding(.vertical, 9)
			Divider()
		}
	}
	private func connect() async {
		guard let all = try? await store.api.connections(id) else { return }
		linked = all.linked.compactMap { l in store.entry(l.id).map { ($0, l.via) } }
		related = all.related
	}
}

struct EditSheet: View {
	let e: Entry
	private var hasTopic: Bool { e.kind == "video" || e.kind == "problem" }
	@ObservedObject private var store = Store.shared
	@Environment(\.dismiss) private var dismiss
	@State private var name = ""
	@State private var topic = ""
	private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text("\(Words.edit) \(Kind.of(e.kind).one.lowercased())").font(Look.book(24))
			TextField(Words.name, text: $name)
			// Chapters always share their book's topic. Pages and books change theirs on the page itself.
			if hasTopic { TopicField(topic: $topic) }
			HStack {
				Spacer()
				Button(Words.cancel) { dismiss() }.keyboardShortcut(.cancelAction)
				Button(Words.save) {
					var fields: [String: Any] = ["title": clean]
					if hasTopic { fields["topic"] = topic }
					Task { await store.edit(e, fields) }
					dismiss()
				}
				.keyboardShortcut(.defaultAction).disabled(clean.isEmpty)
			}
		}
		.textFieldStyle(.roundedBorder).controlSize(.large)
		.padding(24).frame(width: 440)
		.onAppear {
			name = e.title
			topic = e.topic ?? ""
		}
	}
}

struct TopicField: View {
	@Binding var topic: String
	@ObservedObject private var store = Store.shared
	var body: some View {
		HStack {
			TextField(Words.topic, text: $topic, prompt: Text("\(Words.topic) (optional)"))
			Menu("Topics") { ForEach(store.topics, id: \.self) { t in Button(t) { topic = t } } }.fixedSize()
		}
	}
}

/// One note on a page, set like an annotated book: where it's from in the margin, what was kept in the
/// middle, and your own words about it on the right.
struct LeafView: View {
	static let margin: CGFloat = 66
	static let beside: CGFloat = 268
	let e: Entry
	let wide: Bool
	var onTime: ((Double) -> Void)?
	@ObservedObject private var store = Store.shared
	@State private var hovering = false
	/// Just your words beside it, or the note itself too.
	private enum Editing { case own, all }
	@State private var editing: Editing?
	@State private var deleting = false
	@State private var showing = false

	private var type: String { e.meta.type ?? "text" }
	/// For plain text and code your words are the note itself. For everything else they sit beside it.
	private var isOwn: Bool { type == "text" || type == "code" }

	private var inMiddle: Bool { editing == .all && (isOwn || type == "quote") }

	var body: some View {
		Group {
			if wide {
				HStack(alignment: .top, spacing: 0) {
					place.frame(width: Self.margin - 18, alignment: .trailing).padding(.trailing, 18).padding(.top, 5)
					middle.frame(maxWidth: .infinity, alignment: .leading)
					own.frame(width: Self.beside - 28, alignment: .leading).padding(.leading, 28).padding(.top, 4)
				}
			} else {
				VStack(alignment: .leading, spacing: 8) {
					place
					middle
					own
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
		.padding(.vertical, 6)
		.contentShape(Rectangle())
		.overlay(alignment: .bottomLeading) { controls.offset(x: wide ? Self.margin - 8 : -8, y: 24) }
		.id(e.id)
		.onHover { hovering = $0 }
		.contextMenu { NoteActions(e: e, edit: { editing = .all }, delete: { deleting = true }, onPage: true) }
		.modifier(NoteDialogs(e: e, deleting: $deleting, showing: $showing))
		.modifier(MergeTarget(e: e, inset: -10) { store.focus = $0 })
	}

	@ViewBuilder private var place: some View {
		HStack(spacing: 4) {
			if let page = store.pdfPage(e) {
				// The PDF lives on the website, which opens it at this very highlight.
				Link("p. \(page)", destination: URL(string: "?note=\(e.id)", relativeTo: store.webURL(e.parent_id))!.absoluteURL)
					.help("Open the PDF at page \(page) on the website")
			}
			if let t = e.meta.t { Button(clock(t)) { onTime?(t) }.disabled(onTime == nil).help("Play from here") }
			if e.pending { PendingMark() }
		}
		.font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(.secondary).buttonStyle(.plain)
	}

	@ViewBuilder private var middle: some View {
		VStack(alignment: .leading, spacing: 10) {
			TryLabel(e: e)
			if inMiddle {
				editor
			} else if type == "quote", let shape = e.shape {
				RichText(shape, size: 18, serif: true)
			} else if type == "quote" {
				let key = e.meta.key == true
				Text(e.extra).font(Look.book(key ? 27 : 19, key ? .medium : .regular)).lineSpacing(key ? 5 : 7).textSelection(.enabled)
					.fixedSize(horizontal: false, vertical: true).frame(maxWidth: 620, alignment: .leading)
			} else if e.isBareTry {
				EmptyView()
			} else if type == "text" {
				RichText(e.body, size: 16).frame(maxWidth: 620, alignment: .leading)
			} else {
				NoteBody(e: e, large: true, showing: $showing)
			}
		}
	}

	@ViewBuilder private var own: some View {
		if isOwn || inMiddle {
			Color.clear.frame(height: 0)
		} else if editing != nil {
			editor
		} else if !e.body.isEmpty {
			RichText(e.body).foregroundStyle(Look.pen)
		} else if !e.pending {
			Button(Words.ownWords) { editing = .own }.buttonStyle(.plain).font(.system(size: 14)).foregroundStyle(.secondary)
				.opacity(hovering ? 1 : 0)
		}
	}

	private var editor: some View { NoteEditor(e: e, ownOnly: editing == .own) { editing = nil } }
	private var controls: some View {
		HStack(spacing: 10) {
			if type == "quote" && e.shape == nil {
				Button(Words.keyIdea) { Task { await store.edit(e, ["meta": ["key": e.meta.key != true]]) } }
					.foregroundStyle(e.meta.key == true ? AnyShapeStyle(Look.pen) : AnyShapeStyle(.secondary))
			}
			if isOwn || !e.body.isEmpty || type == "quote" { Button(Words.edit) { editing = .all } }
			if Merging.shared.can(e) { Button(Words.merge) { Merging.shared.choose(e) } }
			Button(Words.delete) { deleting = true }
			SourceButton(e: e)
		}
		.buttonStyle(.borderless).font(.system(size: 12)).foregroundStyle(.secondary)
		.disabled(e.pending).opacity(hovering && editing == nil ? 1 : 0)
	}
}

/// Changes a note: what you kept, your own words about it, or both.
struct NoteEditor: View {
	let e: Entry
	let close: () -> Void
	private let both: Bool
	@State private var kept: String
	@State private var own: String
	@State private var saving = false
	@State private var trouble: String?
	@FocusState private var typing: Bool
	init(e: Entry, ownOnly: Bool = false, close: @escaping () -> Void) {
		self.e = e
		self.close = close
		both = !ownOnly && e.keptText != nil
		_kept = State(initialValue: e.keptText ?? "")
		_own = State(initialValue: e.body)
	}
	private var isEmpty: Bool { both && kept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			if both {
				field(Words.keptText, $kept, Look.book(17, .regular), 2...20).focused($typing)
			}
			let font: Font = e.meta.type == "code" ? .system(size: 13, design: .monospaced) : .system(size: 14)
			if both { field(Words.ownWords, $own, font, 2...16) } else { field(Words.ownWords, $own, font, 3...16).focused($typing) }
			if let trouble { Text(trouble).foregroundStyle(.red).font(.system(size: 13)) }
			HStack {
				Button(Words.save) {
					saving = true
					Task {
						trouble = await Store.shared.save(e, e.changes(kept: both ? kept : e.keptText ?? "", own: own))
						saving = false
						if trouble == nil { close() }
					}
				}
				.keyboardShortcut(.return, modifiers: .command).disabled(isEmpty || saving)
				Button(Words.cancel, action: close)
			}
		}
		// Arriving in a field on the Mac selects everything in it, and the next key would replace it all.
		.onAppear { typing = (both ? kept : own).isEmpty }
	}
	private func field(_ label: String, _ text: Binding<String>, _ font: Font, _ lines: ClosedRange<Int>) -> some View {
		TextField(label, text: text, axis: .vertical).lineLimit(lines).textFieldStyle(.plain).font(font).lineSpacing(3)
			.padding(10).background(Look.sunk, in: RoundedRectangle(cornerRadius: 8))
	}
}

struct NoteDialogs: ViewModifier {
	let e: Entry
	@Binding var deleting: Bool
	@Binding var showing: Bool
	func body(content: Content) -> some View {
		content
			.confirmationDialog("Delete this note?", isPresented: $deleting) {
				Button(Words.moveToTrash, role: .destructive) { Task { await Store.shared.delete(e) } }
			} message: {
				Text("It also leaves the website. You can restore it from the trash for 30 days.")
			}
			.sheet(isPresented: $showing) {
				VStack(spacing: 0) {
					HStack {
						Text(e.name).font(.headline).lineLimit(1)
						Spacer()
						Button("Done") { showing = false }.keyboardShortcut(.cancelAction)
					}
					.padding(12)
					if let html = e.meta.html { ArtifactView(html: html) } else { Picture(e: e).padding([.horizontal, .bottom], 12) }
				}
				.frame(minWidth: 860, idealWidth: 1000, minHeight: 620, idealHeight: 700)
			}
	}
}

/// A note among many, on the wall of everything.
struct SnippetCard: View {
	let e: Entry
	var showsOrigin = false
	@ObservedObject private var store = Store.shared
	@State private var hovering = false
	@State private var editing = false
	@State private var deleting = false
	@State private var showing = false

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			TryLabel(e: e)
			if !editing || (e.meta.type != "code" && e.keptText == nil) { main }
			if editing {
				NoteEditor(e: e) { editing = false }
			}
			footer
		}
		.padding(16).frame(maxWidth: .infinity, alignment: .leading)
		.card()
		.id(e.id)
		.onHover { hovering = $0 }
		.contextMenu { menu }
		.modifier(NoteDialogs(e: e, deleting: $deleting, showing: $showing))
	}

	@ViewBuilder private var main: some View {
		if e.meta.type == "quote", let shape = e.shape {
			RichText(shape, size: 15, serif: true)
		} else if e.meta.type == "quote" {
			Text(e.extra).font(Look.book(16, .regular)).lineSpacing(5).textSelection(.enabled)
		} else if e.meta.type != "code" || !editing {
			NoteBody(e: e, showing: $showing)
		}
		if e.meta.type != "code" { words }
	}
	@ViewBuilder private var words: some View {
		if !e.body.isEmpty && !editing {
			RichText(e.body)
				.foregroundStyle(e.meta.type == "text" || e.meta.type == nil ? Color.primary : Look.pen)
		}
	}
	private var menu: some View {
		NoteActions(
			e: e,
			edit: { editing = true }, delete: { deleting = true })
	}

	private var footer: some View {
		HStack(spacing: 8) {
			if let page = e.meta.anchor?.page { Text("p. \(page)") }
			if let t = e.meta.t { Text(clock(t)) }
			if showsOrigin, e.parent_id != nil {
				Button(store.origin(e)) { store.open(e) }.buttonStyle(.plain).lineLimit(1)
			}
			if e.pending { PendingMark() }
			Spacer(minLength: 0)
			SourceButton(e: e).opacity(hovering ? 1 : 0.35)
			Menu("Note options", systemImage: "ellipsis") { menu }
				.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.secondary)
				.opacity(hovering ? 1 : 0.35)
		}
		.font(.system(size: 12)).foregroundStyle(.secondary)
	}
}
