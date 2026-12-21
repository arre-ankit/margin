import MarginCore
import SwiftUI

struct TrashView: View {
	@ObservedObject private var store = Store.shared
	@State private var trash: API.Trash?
	@State private var trouble = ""
	@State private var doomed: API.Trashed?

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 16) {
				Text("Trash").font(Look.book(32))
				if let trash, !trash.entries.isEmpty {
					Text("Things stay here for \(trash.days) days, then they're gone for good.").foregroundStyle(.secondary)
					VStack(spacing: 0) {
						ForEach(trash.entries) { row($0, days: trash.days) }
					}
				}
			}
			.frame(maxWidth: 740, alignment: .leading).frame(maxWidth: .infinity)
			.padding(.horizontal, 28).padding(.vertical, 20)
		}
		.background(Look.ground)
		.overlay {
			if !trouble.isEmpty {
				ContentUnavailableView("Can't open the trash", systemImage: "icloud.slash", description: Text(trouble))
			} else if let trash, trash.entries.isEmpty {
				ContentUnavailableView(
					"Nothing in the trash", systemImage: "trash", description: Text("Anything you delete stays here for \(trash.days) days."))
			}
		}
		.navigationTitle("Trash")
		.task(id: store.synced) { await load() }
		.confirmationDialog(
			"Delete “\(doomed?.entry.name ?? "")” for good?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }),
			presenting: doomed
		) { item in
			Button("Delete for Good", role: .destructive) { act { try await store.api.destroy(item.id) } }
		} message: { _ in
			Text("This can't be undone.")
		}
	}
	private func row(_ item: API.Trashed, days: Int) -> some View {
		let left = max(0, Int((item.deleted.addingTimeInterval(Double(days) * 86400).timeIntervalSinceNow / 86400).rounded(.up)))
		let detail = [
			item.entry.isSnippet ? "Note" : Kind.of(item.entry.kind).one, item.from.map { "from \($0)" },
			item.inside > 0 ? "with \(item.inside) more inside" : nil, left == 1 ? "1 day left" : "\(left) days left",
		]
		return VStack(spacing: 0) {
			HStack {
				VStack(alignment: .leading, spacing: 2) {
					Text(item.entry.name).lineLimit(2)
					Text(detail.compactMap { $0 }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary)
				}
				Spacer()
				Button("Restore") { act { try await store.api.restore(item.id) } }
				Button("Delete Now…") { doomed = item }.buttonStyle(.borderless)
			}
			.padding(.vertical, 10)
			Divider()
		}
	}
	private func act(_ job: @escaping () async throws -> Void) {
		Task {
			do { try await job() } catch { store.problem = error.localizedDescription }
			await store.sync()
			await load()
		}
	}
	private func load() async {
		do {
			trash = try await store.api.trash()
			trouble = ""
		} catch { trouble = error.localizedDescription }
	}
}
