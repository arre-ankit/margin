import MarginCore
import SwiftUI
import UIKit

/// "Share → Margin" in any app. It writes to the same offline outbox as the app, so nothing is lost without a connection.
final class ShareController: UIViewController {
	override func viewDidLoad() {
		super.viewDidLoad()
		let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
		let view = ShareView(
			providers: items.flatMap { $0.attachments ?? [] },
			title: items.compactMap { $0.attributedTitle?.string ?? $0.attributedContentText?.string }.first { !$0.isEmpty && $0.count < 200 },
			words: items.compactMap { $0.attributedContentText?.string }.first { !$0.isEmpty },
			close: { [weak self] saved in
				if saved {
					self?.extensionContext?.completeRequest(returningItems: nil)
				} else {
					self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
				}
			})
		let host = UIHostingController(rootView: view)
		addChild(host)
		host.view.frame = self.view.bounds
		host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		self.view.addSubview(host.view)
		host.didMove(toParent: self)
	}
}

struct ShareView: View {
	let providers: [NSItemProvider]
	let title: String?
	let words: String?
	let close: (Bool) -> Void
	@State private var items: [Incoming]?
	@State private var page = Profile.load("page", Page.self)
	@State private var pages: [Page] = []
	@State private var own = ""
	@State private var busy = false
	@State private var trouble = ""

	var body: some View {
		NavigationStack {
			Form {
				Section { preview }
				Section { TextField(Words.ownWords, text: $own, axis: .vertical).lineLimit(2...6) }
				Section {
					Picker("Save to", selection: $page) {
						Text(Words.everything).tag(Page?.none)
						ForEach(pages, id: \.id) { p in Text(p.book.map { "\(p.title) · \($0)" } ?? p.title).lineLimit(1).tag(Page?.some(p)) }
					}
					.pickerStyle(.navigationLink)
				}
				if !trouble.isEmpty { Section { Text(trouble).foregroundStyle(.red) } }
			}
			.navigationTitle(Profile.name).navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { close(false) } }
				ToolbarItem(placement: .confirmationAction) {
					Button(Words.save, systemImage: "checkmark", action: save).disabled(busy || items?.isEmpty != false)
				}
			}
		}
		.task {
			let known = Snapshot.load(Profile.library, server: Profile.server.absoluteString).entries
			let names = Dictionary(known.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
			let all = known.filter { !$0.isSnippet }.map { Page(id: $0.id, title: $0.name, book: $0.parent_id.flatMap { names[$0] }) }
			let first = [page].compactMap { $0 } + (Profile.load("recent", [Page].self) ?? [])
			var seen: Set<String> = []
			pages = (first + all).filter { seen.insert($0.id).inserted }
			if let page { self.page = pages.first { $0.id == page.id } }
			items = await Incoming.read(providers, title: title, words: words)
		}
	}
	@ViewBuilder private var preview: some View {
		if let items {
			if items.isEmpty { Text("There's nothing here Margin can save.").foregroundStyle(.secondary) }
			ForEach(Array(items.enumerated()), id: \.offset) { _, item in
				switch item {
				case .words(let text, _): Text(text).font(Look.book(17, .regular)).lineLimit(8)
				case .link(let url, let title):
					VStack(alignment: .leading) {
						if let title { Text(title).lineLimit(2) }
						Text(url.absoluteString).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
					}
				case .picture(let data): if let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220) }
				}
			}
		} else {
			ProgressView().frame(maxWidth: .infinity)
		}
	}
	private func save() {
		guard let items, !busy else { return }
		busy = true
		Task {
			do {
				let outbox = try Outbox(folder: Profile.outbox)
				for (capture, picture) in Incoming.captures(items, page: page, own: own) { try await outbox.add(capture, image: picture) }
				// Send it now if that's quick. If not, the app sends it next time it opens.
				let api = API(base: Profile.server, passcode: { Passcode.read() })
				await withTaskGroup(of: Void.self) { group in
					group.addTask { _ = await outbox.flush(api) }
					group.addTask { try? await Task.sleep(for: .seconds(4)) }
					await group.next()
					group.cancelAll()
				}
				close(true)
			} catch {
				trouble = "Couldn't save that. \(error.localizedDescription)"
				busy = false
			}
		}
	}
}
