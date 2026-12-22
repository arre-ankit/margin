import AppKit
import MarginCore
import SwiftUI

private final class KeyPanel: NSPanel {
	override var canBecomeKey: Bool { true }
	override func cancelOperation(_ sender: Any?) { Panels.close() }
}

/// Small windows that open over whatever you're reading, without switching you to Margin.
@MainActor
enum Panels {
	private static var panel: NSPanel?
	static func show(_ view: some View) {
		close()
		let host = NSHostingController(rootView: view)
		let new = KeyPanel(contentViewController: host)
		new.styleMask = [.titled, .fullSizeContentView, .nonactivatingPanel]
		new.titlebarAppearsTransparent = true
		new.titleVisibility = .hidden
		for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
			new.standardWindowButton(button)?.isHidden = true
		}
		new.isMovableByWindowBackground = true
		new.isReleasedWhenClosed = false
		new.level = .floating
		new.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
		new.center()
		new.makeKeyAndOrderFront(nil)
		panel = new
	}
	static func close() {
		panel?.close()
		panel = nil
	}
}

/// A short confirmation that never takes focus from the app being read.
@MainActor
enum Toast {
	private static var panel: NSPanel?
	private static var hide: Task<Void, Never>?
	static func show(_ title: String, _ detail: String, bad: Bool = false) {
		hide?.cancel()
		panel?.orderOut(nil)
		let view = HStack(alignment: .top, spacing: 10) {
			Image(systemName: bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
				.foregroundStyle(bad ? Color.red : Look.marker).font(.system(size: 16))
			VStack(alignment: .leading, spacing: 2) {
				Text(title).font(.system(size: 13, weight: .semibold))
				Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3)
			}
		}
		.fixedSize(horizontal: false, vertical: true)
		.padding(14)
		.frame(width: 310, alignment: .leading)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
		let host = NSHostingView(rootView: view)
		let size = host.fittingSize
		let new = NSPanel(
			contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered, defer: false)
		new.contentView = host
		new.isOpaque = false
		new.backgroundColor = .clear
		new.hasShadow = true
		new.level = .statusBar
		new.ignoresMouseEvents = true
		new.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
		let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
		if let area = screen?.visibleFrame {
			new.setFrameOrigin(NSPoint(x: area.maxX - size.width - 16, y: area.maxY - size.height - 12))
		}
		new.orderFrontRegardless()
		panel = new
		NSAccessibility.post(
			element: NSApp as Any, notification: .announcementRequested,
			userInfo: [.announcement: "\(title). \(detail)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
		hide = Task {
			try? await Task.sleep(for: .seconds(bad ? 5 : 2.2))
			if !Task.isCancelled { new.orderOut(nil) }
		}
	}
}

/// Type to find a page, or to make one with that name.
struct QuickPicker: View {
	let prompt: String
	var canCreate = true
	var hiding: String?
	let close: () -> Void
	let onPick: (Entry) -> Void
	@ObservedObject private var store = Store.shared
	@State private var text = ""
	@State private var at = 0
	@FocusState private var typing: Bool

	private var name: String { text.trimmingCharacters(in: .whitespaces) }
	private var found: [Entry] {
		let pages = store.entries.filter { !$0.isSnippet && $0.id != hiding }
		if name.isEmpty {
			let recent = store.recent.compactMap { store.entry($0.id) }.filter { $0.id != hiding }
			return Array((recent + pages.filter { p in !recent.contains { $0.id == p.id } }).prefix(30))
		}
		return Array(store.search(name, in: pages).prefix(30))
	}
	private var offersNew: Bool {
		canCreate && !name.isEmpty && !found.contains { $0.title.caseInsensitiveCompare(name) == .orderedSame }
	}

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 10) {
				Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
				TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 18))
					.focused($typing)
					.onSubmit { choose(at) }
					.onKeyPress(.downArrow) { move(1) }
					.onKeyPress(.upArrow) { move(-1) }
			}
			.padding(16)
			Divider()
			ScrollViewReader { scroll in
				ScrollView {
					VStack(spacing: 2) {
						ForEach(Array(found.enumerated()), id: \.element.id) { i, e in
							row(i, Kind.of(e.kind).symbol, e.name, store.origin(e).isEmpty ? [Kind.of(e.kind).one, e.topic].compactMap { $0 }.joined(separator: " · ") : store.origin(e))
						}
						if offersNew { row(found.count, "plus", "\(Words.new) \(Kind.page.one.lowercased()) “\(name)”", "Start it now and add details later") }
						if found.isEmpty && !offersNew {
							Text(canCreate ? "Type a name to start your first page." : "Nothing matches.").foregroundStyle(.secondary).padding(30)
						}
					}
					.padding(8)
				}
				.onChange(of: at) { scroll.scrollTo(at) }
			}
			.frame(height: 300)
		}
		.frame(width: 520)
		.onAppear { typing = true }
		.onChange(of: text) { at = 0 }
		.onExitCommand(perform: close)
	}
	private func row(_ i: Int, _ symbol: String, _ title: String, _ detail: String) -> some View {
		Button { choose(i) } label: {
			HStack(spacing: 12) {
				Image(systemName: symbol).frame(width: 20)
				VStack(alignment: .leading, spacing: 1) {
					Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1)
					Text(detail).font(.system(size: 12)).opacity(0.7).lineLimit(1)
				}
				Spacer()
			}
			.padding(.horizontal, 10).padding(.vertical, 7)
			.foregroundStyle(i == at ? Look.onMarker : .primary)
			.background(i == at ? Look.marker : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain).id(i)
	}
	private func move(_ by: Int) -> KeyPress.Result {
		at = min(max(0, at + by), max(0, found.count - (offersNew ? 0 : 1)))
		return .handled
	}
	private func choose(_ i: Int) {
		if found.indices.contains(i) {
			let e = found[i]
			close()
			onPick(e)
		} else if offersNew {
			let title = name
			close()
			Task { onPick(await store.make(.page, title: title)) }
		}
	}
}

struct NoteView: View {
	let page: Page
	@State private var text = ""
	@FocusState private var typing: Bool
	private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text(page.title).font(Look.book(17))
			TextEditor(text: $text).font(.system(size: 15)).scrollContentBackground(.hidden).focused($typing)
				.frame(width: 440, height: 150)
			HStack {
				Spacer()
				Button(Words.cancel) { Panels.close() }.keyboardShortcut(.cancelAction)
				Button(Words.save) {
					Panels.close()
					Task { await Store.shared.save(Capture(kind: .text, text: words, page: page)) }
				}
				.keyboardShortcut(.return, modifiers: .command)
				.help("⌘ Return")
				.disabled(words.isEmpty)
			}
		}
		.padding(20)
		.onAppear { typing = true }
	}
}
