import MarginCore
import SwiftUI
import WebKit

struct PageView: View {
	let id: String
	@ObservedObject private var store = Store.shared
	@Environment(\.dismiss) private var dismiss
	@State private var linked: [(entry: Entry, via: String?)] = []
	@State private var related: [Entry] = []
	@State private var linking = false
	@State private var editing = false
	@State private var deleting = false
	@State private var chapter = ""
	@State private var dropping = false

	var body: some View {
		if let e = store.entry(id) {
			content(e)
		} else {
			ContentUnavailableView("This page was deleted", systemImage: "doc.text.magnifyingglass")
		}
	}

	private func content(_ e: Entry) -> some View {
		let notes = store.snippets(id)
		return ScrollViewReader { scroll in
			ScrollView {
				VStack(alignment: .leading, spacing: 30) {
					heading(e)
					if e.kind == "book" { chapters(e) }
					if e.kind == "problem" {
						ForEach(Words.stages, id: \.id) { s in
							VStack(alignment: .leading, spacing: 10) {
								Text(s.label).font(.headline)
								ForEach(notes.filter { ($0.meta.stage ?? "notes") == s.id }.reversed()) { SnippetCard(e: $0) }
								Composer(parent: e, prompt: s.hint, stage: s.id, startsAsCode: s.code).card()
							}
						}
					} else {
						VStack(alignment: .leading, spacing: 12) {
							Composer(parent: e).card()
							ForEach(notes) { SnippetCard(e: $0) }
						}
					}
					connections(e)
				}
				.frame(maxWidth: 740).frame(maxWidth: .infinity)
				.padding(.horizontal, 28).padding(.vertical, 24)
			}
			.onAppear { if let focus = store.focus { scroll.scrollTo(focus, anchor: .center) } }
			.onChange(of: store.focus) { if let focus = store.focus { withAnimation { scroll.scrollTo(focus, anchor: .center) } } }
		}
		.background(Look.ground)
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

	private func heading(_ e: Entry) -> some View {
		let live = store.page?.id == id
		return VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 6) {
				if let parent = store.entry(e.parent_id) {
					Button(parent.name) { store.open(parent) }.buttonStyle(.plain)
				} else {
					Text(Kind.of(e.kind).one)
					if let topic = e.topic {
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
				if let author = e.meta.author, !author.isEmpty { Text(author).foregroundStyle(.secondary) }
				if let url = e.meta.url.flatMap(Paste.link) { Link(Words.openOriginal, destination: url) }
				if e.file("pdf") != nil || store.entry(e.parent_id)?.file("pdf") != nil {
					Link("Read PDF on the website", destination: store.webURL(id))
				}
			}
			.font(.system(size: 13))
			if live {
				Text(
					"Select text in any app and press \(store.shortcuts[.text]?.label ?? ""), or \(store.shortcuts[.shot]?.label ?? "") for a screenshot."
				)
				.font(.system(size: 13)).foregroundStyle(.secondary)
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
	@ObservedObject private var store = Store.shared
	@Environment(\.dismiss) private var dismiss
	@State private var name = ""
	@State private var topic = ""
	private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text("\(Words.edit) \(Kind.of(e.kind).one.lowercased())").font(Look.book(24))
			TextField(Words.name, text: $name)
			// Chapters always share their book's topic.
			if e.parent_id == nil { TopicField(topic: $topic) }
			HStack {
				Spacer()
				Button(Words.cancel) { dismiss() }.keyboardShortcut(.cancelAction)
				Button(Words.save) {
					var fields: [String: Any] = ["title": clean]
					if e.parent_id == nil { fields["topic"] = topic }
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

struct SnippetCard: View {
	let e: Entry
	var showsOrigin = false
	@ObservedObject private var store = Store.shared
	@State private var hovering = false
	@State private var editing = false
	@State private var deleting = false
	@State private var showing = false
	@State private var draft = ""

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			main
			if editing {
				TextField(Words.ownWords, text: $draft, axis: .vertical).lineLimit(3...16).textFieldStyle(.roundedBorder)
					.font(e.meta.type == "code" ? .system(size: 13, design: .monospaced) : .system(size: 14))
				HStack {
					Spacer()
					Button(Words.cancel) { editing = false }
					Button(Words.save) {
						Task {
							await store.edit(e, ["body": draft])
							editing = false
						}
					}
					.keyboardShortcut(.return, modifiers: .command)
				}
			}
			footer
		}
		.padding(16).frame(maxWidth: .infinity, alignment: .leading)
		.card()
		.overlay {
			if store.focus == e.id && !showsOrigin {
				RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Look.marker, lineWidth: 3)
			}
		}
		.id(e.id)
		.onHover { hovering = $0 }
		.contextMenu { actions }
		.confirmationDialog("Delete this note?", isPresented: $deleting) {
			Button(Words.moveToTrash, role: .destructive) { Task { await store.delete(e) } }
		} message: {
			Text("It also leaves the website. You can restore it from the trash for 30 days.")
		}
		.sheet(isPresented: $showing) {
			VStack(spacing: 0) {
				HStack {
					Text(e.name).font(.headline)
					Spacer()
					Button("Done") { showing = false }.keyboardShortcut(.cancelAction)
				}
				.padding(12)
				ArtifactView(html: e.meta.html ?? "")
			}
			.frame(minWidth: 860, minHeight: 620)
		}
	}

	@ViewBuilder private var main: some View {
		switch e.meta.type {
		case "quote":
			Text(marked).font(Look.book(16, .regular)).lineSpacing(5).textSelection(.enabled)
			words
		case "code":
			if !editing {
				if let language = e.meta.language, language != "Other" { Text(language).font(.caption).foregroundStyle(.secondary) }
				ScrollView(.horizontal) { Text(e.body).font(.system(size: 13, design: .monospaced)).textSelection(.enabled).fixedSize() }
			}
		case "image", "drawing":
			Picture(e: e).clipShape(RoundedRectangle(cornerRadius: 6))
			words
		case "ink":
			InkView(strokes: e.meta.strokes ?? [])
		case "artifact" where e.meta.html != nil:
			Button { showing = true } label: {
				HStack {
					Image(systemName: "sparkles.rectangle.stack").font(.title2)
					Text(e.name).fontWeight(.semibold).multilineTextAlignment(.leading)
					Spacer()
					Text("Open").foregroundStyle(.secondary)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			words
		default:
			if let url = e.meta.url.flatMap(Paste.link) {
				Link(destination: url) {
					VStack(alignment: .leading) {
						Text(e.name).fontWeight(.semibold)
						Text(url.absoluteString).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
					}
				}
				.buttonStyle(.plain)
			}
			words
		}
	}
	@ViewBuilder private var words: some View {
		if !e.body.isEmpty && !editing {
			Text(
				(try? AttributedString(
					markdown: e.body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(e.body)
			)
			.font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
		}
	}
	@Environment(\.colorScheme) private var scheme
	private var marked: AttributedString {
		var text = AttributedString(e.extra)
		if scheme == .dark { text.underlineStyle = Text.LineStyle(pattern: .solid, color: Look.marker) } else { text.backgroundColor = Look.marker.opacity(0.5) }
		return text
	}

	private var footer: some View {
		HStack(spacing: 8) {
			if let page = e.meta.anchor?.page { chip("p. \(page)") }
			if let t = e.meta.t { chip(clock(t)) }
			if showsOrigin, e.parent_id != nil {
				Button(store.origin(e)) { store.open(e) }.buttonStyle(.plain).lineLimit(1)
			} else if let source = e.meta.source, let label = source.title ?? source.app {
				if let url = source.url.flatMap(Paste.link) { Link(label, destination: url).lineLimit(1) } else { Text(label).lineLimit(1) }
			}
			if e.pending { PendingMark() }
			Spacer(minLength: 0)
			Menu("Note options", systemImage: "ellipsis") { actions }
				.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.secondary)
				.opacity(hovering ? 1 : 0.35)
		}
		.font(.system(size: 12)).foregroundStyle(.secondary)
	}
	private func chip(_ text: String) -> some View {
		Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(Look.onMarker)
			.padding(.horizontal, 6).padding(.vertical, 2).background(Look.marker, in: RoundedRectangle(cornerRadius: 5))
	}
	@ViewBuilder private var actions: some View {
		Button(e.meta.type == "quote" && e.body.isEmpty ? Words.addNote : Words.edit) {
			draft = e.body
			editing = true
		}
		.disabled(e.pending)
		Button("Copy text") {
			NSPasteboard.general.clearContents()
			NSPasteboard.general.setString([e.extra, e.body].filter { !$0.isEmpty }.joined(separator: "\n\n"), forType: .string)
		}
		.disabled(e.extra.isEmpty && e.body.isEmpty)
		Divider()
		Button("\(Words.delete)…", role: .destructive) { deleting = true }
	}
}

/// Handwriting made on a PDF page, cropped to what was written.
struct InkView: View {
	let strokes: [Stroke]
	private var box: CGRect {
		let points = strokes.flatMap(\.points).filter { $0.count >= 2 }
		guard let first = points.first else { return .zero }
		return points.reduce(CGRect(x: first[0], y: first[1], width: 0, height: 0)) {
			$0.union(CGRect(x: $1[0], y: $1[1], width: 0.1, height: 0.1))
		}.insetBy(dx: -16, dy: -16)
	}
	var body: some View {
		let box = box
		Canvas { g, size in
			let scale = size.width / max(1, box.width)
			for s in strokes {
				var path = Path()
				path.addLines(s.points.filter { $0.count >= 2 }.map { CGPoint(x: ($0[0] - box.minX) * scale, y: ($0[1] - box.minY) * scale) })
				g.stroke(path, with: .color(color(s.color)), style: StrokeStyle(lineWidth: s.size * 0.8 * scale, lineCap: .round, lineJoin: .round))
			}
		}
		.aspectRatio(max(0.2, box.width / max(1, box.height)), contentMode: .fit)
		.background(.white, in: RoundedRectangle(cornerRadius: 6))
		.accessibilityLabel(Words.drawing)
	}
	private func color(_ hex: String) -> Color {
		let n = UInt32(hex.dropFirst(), radix: 16) ?? 0x1B2422
		return Look.adaptive(n, n)
	}
}

/// A pasted artifact runs here with no address of its own, so it can't reach Margin or your sign-in.
struct ArtifactView: NSViewRepresentable {
	let html: String
	func makeCoordinator() -> Guard { Guard() }
	func makeNSView(context: Context) -> WKWebView {
		let config = WKWebViewConfiguration()
		config.websiteDataStore = .nonPersistent()
		let view = WKWebView(frame: .zero, configuration: config)
		view.navigationDelegate = context.coordinator
		view.loadHTMLString(html, baseURL: nil)
		return view
	}
	func updateNSView(_ view: WKWebView, context: Context) {}
	final class Guard: NSObject, WKNavigationDelegate {
		func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
			guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
			if url.scheme == "https" || url.scheme == "http" { NSWorkspace.shared.open(url) }
			return url.scheme == "about" ? .allow : .cancel
		}
	}
}
