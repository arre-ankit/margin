import MarginCore
import SwiftUI

struct NewPageSheet: View {
	@State var kind: Kind
	var inTopic: String?
	let onMade: (Entry) -> Void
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
	var body: some View {
		NavigationStack {
			Form {
				Section {
					Picker("Kind", selection: $kind) { ForEach(Kind.all) { Text($0.one).tag($0) } }.pickerStyle(.segmented)
						.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
				}
				Section {
					TextField(label, text: $name).font(.title3).focused($typing).submitLabel(kind == .book ? .search : .done)
						.keyboardType(kind == .video ? .URL : .default).textInputAutocapitalization(kind == .video ? .never : .words)
					if kind == .book { ForEach(found) { book in Button { pick(book) } label: { row(book) }.tint(.primary) } }
				} footer: {
					if !error.isEmpty { Text(error).foregroundStyle(.red) } else if kind == .book && !status.isEmpty { Text(status) }
				}
				if kind == .book {
					Section { TextField(Words.author, text: $author) }
					Section(Words.chaptersField) { TextField("Optional", text: $chapters, axis: .vertical).lineLimit(3...14) }
				}
				TopicSection(topic: $topic)
				Section { Toggle("Save everything I capture here", isOn: $captureHere) }
			}
			.navigationTitle("\(Words.new) \(kind.one.lowercased())").navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
				ToolbarItem(placement: .confirmationAction) {
					Button(Words.create, systemImage: "checkmark", action: create).disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
				}
			}
		}
		.onAppear {
			typing = true
			if topic.isEmpty, let inTopic { topic = inTopic }
		}
		.onChange(of: kind) { error = "" }
		.task(id: [kind.id, name]) { await search() }
	}
	private func row(_ book: API.Book) -> some View {
		HStack(spacing: 14) {
			AsyncImage(url: book.cover.flatMap { URL(string: "https://covers.openlibrary.org/b/id/\($0)-M.jpg") }) {
				$0.resizable().aspectRatio(contentMode: .fill)
			} placeholder: {
				Look.sunk
			}
			.frame(width: 38, height: 56).clipShape(RoundedRectangle(cornerRadius: 5))
			VStack(alignment: .leading, spacing: 2) {
				Text(book.title).lineLimit(2)
				Text([book.author, book.year.map(String.init) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
					.lineLimit(1)
			}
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
		} catch { if !Task.isCancelled { status = "Can't search right now. You can still type the details yourself." } }
	}
	private func pick(_ book: API.Book) {
		picked = book
		name = book.title
		author = book.author
		found = []
		chapters = ""
		status = Words.findingChapters
		typing = false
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
	private func create() {
		let text = name.trimmingCharacters(in: .whitespaces)
		guard !busy, !text.isEmpty else { return }
		if kind == .video && Paste.youtube(text) == nil { return error = Words.notYouTube }
		let url = Paste.link(text)?.absoluteString
		var title = kind == .video ? "" : text
		if kind == .problem, url != nil {
			guard let found = Paste.leetcode(text) else { return error = Words.notLeetCode }
			title = found
		}
		busy = true
		Task {
			let made = await store.make(
				kind, title: title, topic: topic.isEmpty && kind == .problem ? "DSA" : topic,
				author: kind != .book || author.isEmpty ? nil : author, url: url,
				cover: kind == .book ? picked?.cover : nil, chapters: kind == .book ? Paste.chapters(chapters) : [])
			if captureHere { store.capture(to: made) }
			dismiss()
			onMade(made)
		}
	}
}
