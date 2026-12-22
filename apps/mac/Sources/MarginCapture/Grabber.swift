import AppKit
import ApplicationServices
import Carbon.HIToolbox
import MarginCore

/// Gets things out of whichever app is in front.
@MainActor
enum Grabber {
	private(set) static var busy = false
	static var front: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }

	private static func read(_ element: AXUIElement, _ name: String) -> AnyObject? {
		var value: AnyObject?
		return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
	}

	static func source() -> Source {
		guard let app = front, app != .current else { return Source() }
		var source = Source(app: app.localizedName)
		guard AXIsProcessTrusted() else { return source }
		let element = AXUIElementCreateApplication(app.processIdentifier)
		AXUIElementSetMessagingTimeout(element, 0.4)
		if let window = read(element, kAXFocusedWindowAttribute) {
			let window = window as! AXUIElement
			source.title = read(window, kAXTitleAttribute) as? String
			// Browsers put the page address here. Skip file:// paths: they'd only reveal folders on this Mac.
			if let url = read(window, kAXDocumentAttribute) as? String, url.hasPrefix("http") { source.url = url }
		}
		return source
	}

	/// The words, and the formatted copy of them if the app offers one.
	struct Selection {
		var text: String
		var html: String?
	}

	static func selection() async -> Selection? {
		var words: String?
		if let app = front {
			let element = AXUIElementCreateApplication(app.processIdentifier)
			AXUIElementSetMessagingTimeout(element, 0.4)
			if let focused = read(element, kAXFocusedUIElementAttribute),
				let text = read(focused as! AXUIElement, kAXSelectedTextAttribute) as? String,
				!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			{
				// Code needs no formatting, and with nothing selected some editors copy the whole line.
				if Clean.isEditor(app.bundleIdentifier) { return Selection(text: text) }
				words = text
			}
		}
		// Asking for the selection directly only ever gives plain words, so copying comes first.
		if let copied = await copied() { return copied }
		return words.map { Selection(text: $0) }
	}

	/// Many apps don't share their selection, so press ⌘C for the user and then put their clipboard back.
	private static func copied() async -> Selection? {
		busy = true
		defer {
			Clipboard.shared.skipCurrent()
			busy = false
		}
		// A password field is focused somewhere. Leave it alone.
		if IsSecureEventInputEnabled() { return nil }
		// Wait for the shortcut's own keys to come up, or the app would see ⌃⌥⌘C.
		for _ in 0..<60 {
			if CGEventSource.flagsState(.combinedSessionState)
				.isDisjoint(with: [.maskControl, .maskAlternate, .maskShift, .maskCommand])
			{ break }
			try? await Task.sleep(for: .milliseconds(20))
		}
		let board = NSPasteboard.general
		let saved = (board.pasteboardItems ?? []).map { item in
			let copy = NSPasteboardItem()
			for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
			return copy
		}
		let before = board.changeCount
		let keys = CGEventSource(stateID: .privateState)
		for down in [true, false] {
			let event = CGEvent(keyboardEventSource: keys, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: down)
			event?.flags = .maskCommand
			event?.post(tap: .cghidEventTap)
		}
		for _ in 0..<40 where board.changeCount == before { try? await Task.sleep(for: .milliseconds(20)) }
		guard board.changeCount != before else { return nil }
		let ours = board.changeCount
		try? await Task.sleep(for: .milliseconds(30))
		let text = board.string(forType: .string)
		let html = formatted(board)
		// If something else was copied in the meantime, that's now the user's clipboard.
		if board.changeCount == ours {
			board.clearContents()
			if !saved.isEmpty { board.writeObjects(saved) }
		}
		guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
		return Selection(text: text, html: html)
	}

	/// Browsers and chat apps put HTML on the clipboard. Notes, Pages and Word may only offer rich text.
	static func formatted(_ board: NSPasteboard) -> String? {
		if let html = board.string(forType: .html) { return html }
		guard let rtf = board.data(forType: .rtf), rtf.count < 2_000_000, let text = NSAttributedString(rtf: rtf, documentAttributes: nil),
			let data = try? text.data(
				from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.html])
		else { return nil }
		return String(data: data, encoding: .utf8)
	}

	/// macOS's own crosshair: drag an area, or press Space to pick a window. Nil if cancelled.
	static func screenshot() async -> Data? {
		let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
		defer { try? FileManager.default.removeItem(at: file) }
		await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
			let task = Process()
			task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
			task.arguments = ["-i", "-o", "-x", file.path]
			task.terminationHandler = { _ in done.resume() }
			do { try task.run() } catch { done.resume() }
		}
		return try? Data(contentsOf: file)
	}
}
