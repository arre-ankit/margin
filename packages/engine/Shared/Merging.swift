import MarginCore
import SwiftUI

extension Store {
	/// Saves changes to a note, or says why it couldn't, so what you typed can stay on screen.
	func save(_ e: Entry, _ fields: [String: Any]) async -> String? {
		do { try await api.edit(e.id, fields) } catch { return error.localizedDescription }
		await sync()
		return nil
	}
}

/// Joining two notes on a page: choose one, pick the other, and undo it if it reads worse.
@MainActor
final class Merging: ObservableObject {
	static let shared = Merging()
	/// The note you chose, while you pick the other.
	@Published private(set) var chosen: Entry?
	/// The note that went to the trash in the last merge.
	@Published private(set) var gone: String?
	@Published private(set) var problem: String?
	@Published private var busy = false
	private var hide: Task<Void, Never>?
	private var store: Store { .shared }

	func can(_ e: Entry) -> Bool { e.parent_id.map { store.snippets($0).contains { Merge.can(e, $0) } } ?? false }
	func choose(_ e: Entry) {
		close()
		chosen = e
	}
	func close() {
		hide?.cancel()
		(chosen, gone, problem) = (nil, nil, nil)
	}
	/// Gives back the note that now holds both.
	func pick(_ other: Entry) async -> String? {
		guard let chosen, !busy, let page = store.entry(other.parent_id) else { return nil }
		busy = true
		defer { busy = false }
		let order = Merge.inOrder(store.snippets(page.id), page.kind, stages: Words.stages.map(\.id)).map(\.id)
		let pair = [chosen.id, other.id].sorted { order.firstIndex(of: $0) ?? 0 < order.firstIndex(of: $1) ?? 0 }
		do {
			let made = try await store.api.merge(pair[0], pair[1])
			await store.sync()
			close()
			gone = made.gone
			hide = Task {
				try? await Task.sleep(for: .seconds(10))
				if !Task.isCancelled && problem == nil { close() }
			}
			return made.id
		} catch {
			problem = error.localizedDescription
			return nil
		}
	}
	func undo() async {
		guard let gone, !busy else { return }
		busy = true
		defer { busy = false }
		do {
			try await store.api.unmerge(gone)
			await store.sync()
			close()
		} catch {
			hide?.cancel()
			problem = error.localizedDescription
		}
	}
}

/// What to do next while merging, and a way back once it's done.
struct MergeBar: View {
	@ObservedObject private var merging = Merging.shared
	var body: some View {
		if merging.chosen != nil || merging.gone != nil {
			HStack(spacing: 14) {
				Text(merging.problem ?? (merging.chosen != nil ? Words.mergePick : Words.merged)).font(.system(size: 14, weight: .medium))
					.fixedSize(horizontal: false, vertical: true)
				if merging.gone != nil && merging.problem == nil { Button(Words.undo) { Task { await merging.undo() } }.buttonStyle(MarkerButton()) }
				Button(merging.chosen != nil ? Words.cancel : Words.close, action: merging.close).buttonStyle(.plain).font(.system(size: 14))
					.foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
			}
			.padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 9)
			.background(.regularMaterial, in: Capsule())
			.overlay { Capsule().stroke(.primary.opacity(0.12)) }
			.shadow(color: .black.opacity(0.16), radius: 12, y: 5)
			.transition(.move(edge: .bottom).combined(with: .opacity))
		}
	}
}

/// While you're picking, a note is one big button, or steps back if it can't be merged.
struct MergeTarget: ViewModifier {
	let e: Entry
	var inset: CGFloat = 0
	let onMerged: (String) -> Void
	@ObservedObject private var merging = Merging.shared
	private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }
	func body(content: Content) -> some View {
		if let chosen = merging.chosen {
			let can = Merge.can(chosen, e)
			content.allowsHitTesting(false).opacity(can || chosen.id == e.id ? 1 : 0.35)
				.accessibilityHidden(can)
				.overlay {
					if chosen.id == e.id {
						shape.stroke(Look.marker, lineWidth: 2.5).padding(inset)
					} else if can {
						Button {
							Task { if let id = await merging.pick(e) { onMerged(id) } }
						} label: {
							shape.fill(Look.pen.opacity(0.07)).overlay { shape.stroke(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])) }
								.contentShape(Rectangle())
						}
						.buttonStyle(.plain).padding(inset).accessibilityLabel("\(Words.mergeThis): \(e.name)")
					}
				}
		} else {
			content
		}
	}
}

/// Where a note came from. It stays out of the way until you ask.
struct SourceButton: View {
	let e: Entry
	@State private var open = false
	var body: some View {
		if !e.allSources.isEmpty {
			Button { open = true } label: { Image(systemName: "info.circle").contentShape(Rectangle()) }
				.buttonStyle(.plain).foregroundStyle(.secondary).help(Words.cameFrom).accessibilityLabel(Words.cameFrom)
				.popover(isPresented: $open) {
					VStack(alignment: .leading, spacing: 10) {
						Text(Words.cameFrom).font(.system(size: 12)).foregroundStyle(.secondary)
						ForEach(e.allSources, id: \.self) { s in
							let title = s.title ?? s.app ?? s.url ?? ""
							if let url = s.url.flatMap(Paste.link) { Link(title, destination: url) } else { Text(title) }
						}
					}
					.font(.system(size: 14)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
					.frame(maxWidth: 300, alignment: .leading).padding(16)
					#if os(iOS)
						.presentationCompactAdaptation(.popover)
					#endif
				}
		}
	}
}
