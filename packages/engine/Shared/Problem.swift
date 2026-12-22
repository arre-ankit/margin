import MarginCore
import SwiftUI

/// What the Mac and iPhone apps show on a problem's page, and the rule for when to solve it again.
extension Store {
	func tries(_ e: Entry) -> [Entry] { snippets(e.id).filter { $0.meta.result != nil } }
	/// The day to solve this again, or nothing before the first try.
	func again(_ e: Entry) -> Date? {
		Problems.again(tries(e), days: Dictionary(uniqueKeysWithValues: Words.results.map { ($0.id, $0.days) }))
	}
	func isDue(_ e: Entry) -> Bool { e.kind == "problem" && again(e).map { $0 <= Date() } ?? false }
}

func shortDay(_ d: Date) -> String {
	let sameYear = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year)
	return d.formatted(sameYear ? .dateTime.day().month() : .dateTime.day().month().year())
}

extension Entry {
	/// "Not tried yet", "Solve again" or "Solve again 3 Jan".
	@MainActor var againText: String {
		guard let day = Store.shared.again(self) else { return Words.notTried }
		return day <= Date() ? Words.solveAgain : "\(Words.solveAgain) \(shortDay(day))"
	}
	/// A try with nothing written says something on its problem's page, and nothing among other notes.
	var isBareTry: Bool { meta.result != nil && body.isEmpty }
}

/// "200 · Medium · Array, Matrix". The patterns give the answer away, so they stay out of sight while you test yourself.
struct ProblemFacts: View {
	let e: Entry
	let testing: Bool
	var body: some View {
		let known = [e.meta.number, e.meta.difficulty, testing ? nil : e.meta.patterns?.joined(separator: ", ")].compactMap { $0 }
		if !known.isEmpty { Text(known.joined(separator: " · ")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
		if !testing { Text(e.againText).foregroundStyle(.secondary) }
	}
}

/// An example to go by, and the trick, covered until you ask for it.
struct ProblemTop: View {
	let e: Entry
	@ObservedObject private var store = Store.shared
	@State private var open = false
	@State private var editing = false
	@State private var text = ""
	private var trick: String { e.meta.trick ?? "" }
	private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
	var body: some View {
		if let example = e.meta.example {
			VStack(alignment: .leading, spacing: 12) {
				Text(Words.example).font(.headline)
				ScrollView(.horizontal) {
					Text(example).font(.system(size: 13, design: .monospaced)).lineSpacing(4).textSelection(.enabled).fixedSize().padding(16)
				}
				.frame(maxWidth: .infinity, alignment: .leading).background(Look.sunk, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
			}
		}
		VStack(alignment: .leading, spacing: 12) {
			Text(Words.trick).font(.headline)
			if editing || trick.isEmpty { field } else if open { shown } else { covered }
		}
	}
	private var field: some View {
		HStack(spacing: 10) {
			TextField(Words.trickHint, text: $text, axis: .vertical).textFieldStyle(.plain).lineLimit(1...4).disabled(e.pending)
			if editing { Button(Words.cancel) { editing = false }.buttonStyle(.borderless) }
			if typed != trick && (editing || !typed.isEmpty) {
				Button(Words.save) {
					Task {
						await store.edit(e, ["meta": ["trick": typed]])
						editing = false
						open = true
					}
				}
				.buttonStyle(MarkerButton())
			}
		}
		.padding(14).card()
	}
	private var shown: some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(trick).font(Look.book(20)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
			HStack(spacing: 16) {
				Button(Words.hideTrick) { withAnimation { open = false } }
				Button(Words.edit) {
					text = trick
					editing = true
				}
				.disabled(e.pending)
			}
			.buttonStyle(.borderless).font(.footnote).foregroundStyle(.secondary)
		}
	}
	private var covered: some View {
		Button { withAnimation { open = true } } label: {
			Text(Words.showTrick).font(Look.book(17)).foregroundStyle(.secondary).padding(18).frame(maxWidth: .infinity)
				.background(Look.sunk, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}

/// Your old tries and the solution, put away because it's time to solve this again.
struct HiddenNotes: View {
	let show: () -> Void
	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			Text(Words.timeAgain).font(.headline)
			Text(Words.hiddenNotes).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
			Button(Words.showNotes, action: show).buttonStyle(.borderless)
		}
	}
}

/// "Needed a hint  19 Dec", above whatever you wrote.
struct TryLabel: View {
	let e: Entry
	var body: some View {
		if let result = Words.results.first(where: { $0.id == e.meta.result }) {
			HStack(alignment: .firstTextBaseline, spacing: 8) {
				Text(result.label).fontWeight(.semibold)
				Text(shortDay(e.date)).font(.footnote).foregroundStyle(.secondary)
			}
		}
	}
}

/// Saves a try by saying how it went, with your code, a few words, or nothing.
struct TryBox: View {
	let parent: Entry
	var onSaved: () -> Void = {}
	@ObservedObject private var store = Store.shared
	@State private var text = ""
	@State private var code = true
	private var draft: String { "\(parent.id)/try" }
	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			TextField(Words.stages.first { $0.id == Problems.stage }?.hint ?? "", text: $text, axis: .vertical).textFieldStyle(.plain).lineLimit(3...16)
				.font(code ? .system(size: 14, design: .monospaced) : .body)
				.autocorrectionDisabled(code)
				#if os(iOS)
					.textInputAutocapitalization(code ? .never : .sentences)
				#endif
			Toggle(Words.code, systemImage: "chevron.left.forwardslash.chevron.right", isOn: $code).toggleStyle(.button).labelStyle(.titleAndIcon)
				.font(.footnote)
			Divider()
			Text(Words.howDidItGo).font(.footnote).foregroundStyle(.secondary)
			// Side by side if there's room for all three.
			ViewThatFits(in: .horizontal) {
				HStack(spacing: 8) { results }
				VStack(alignment: .leading, spacing: 8) { results }
			}
		}
		.onAppear { text = store.drafts[draft] ?? "" }
		.onChange(of: text) { store.drafts[draft] = text.isEmpty ? nil : text }
	}
	private var results: some View {
		ForEach(Words.results, id: \.id) { r in Button(r.label) { save(r.id) }.buttonStyle(.bordered).fixedSize() }
	}
	private func save(_ result: String) {
		let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
		let isCode = code && !words.isEmpty
		var capture = Capture(
			kind: isCode ? .code : .text, text: isCode ? text.trimmingCharacters(in: .newlines) : words,
			page: Page(id: parent.id, title: parent.name), stage: Problems.stage)
		capture.result = result
		text = ""
		Task { [capture] in
			await store.save(capture)
			onSaved()
		}
	}
}

/// Shows all problems, only those to solve again, or only those you haven't tried.
struct ProblemFilter: View {
	@Binding var only: String
	var body: some View {
		Picker("Show", selection: $only) {
			Text(Words.all).tag("")
			Text(Words.solveAgain).tag("due")
			Text(Words.notTried).tag("new")
		}
		.pickerStyle(.segmented).labelsHidden()
	}
}

extension Store {
	/// Whether something belongs on a shelf that's showing only part of it.
	func fits(_ e: Entry, _ only: String) -> Bool {
		if only.isEmpty { return true }
		if e.kind == "problem" { return only == "due" ? isDue(e) : tries(e).isEmpty }
		return e.watch == only
	}
}
