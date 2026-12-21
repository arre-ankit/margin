import AppKit
import MarginCore

/// What the shortcuts, the menu bar and the buttons all do.
@MainActor
enum Actions {
	private static var grabbing = false

	/// Whatever was grabbed is held while a page is chosen, so the first capture isn't lost.
	private static func withPage(_ then: @escaping (Page) -> Void) {
		if let page = Store.shared.page { return then(page) }
		pickPage(
			QuickPicker(prompt: "Where should this go?", close: Panels.close) {
				Store.shared.capture(to: $0)
				if let page = Store.shared.page { then(page) }
			})
	}

	/// The list of pages is part of the library, so it needs unlocking too.
	private static func pickPage(_ picker: QuickPicker) {
		Task { if await Lock.shared.unlock() { Panels.show(picker) } }
	}

	static func run(_ action: Action) {
		switch action {
		case .page:
			pickPage(
				QuickPicker(prompt: "Capture to…", close: Panels.close) {
					Store.shared.capture(to: $0)
					Toast.show("Capturing to \($0.name)", "Everything you grab goes here until you change it.")
				})
		case .note: withPage { Panels.show(NoteView(page: $0)) }
		case .text: grab(text)
		case .shot: grab { await shot(markup: false) }
		case .markup: grab { await shot(markup: true) }
		}
	}
	private static func grab(_ job: @escaping () async -> Void) {
		guard !grabbing else { return }
		grabbing = true
		Task {
			await job()
			grabbing = false
		}
	}

	private static func text() async {
		guard AXIsProcessTrusted() else {
			Toast.show("Turn on Accessibility", "\(Store.name) needs it to read selected text.", bad: true)
			return askAccessibility()
		}
		let source = Grabber.source()
		let app = Grabber.front?.bundleIdentifier
		guard let found = await Grabber.selection() else {
			return Toast.show("Nothing selected", "Select some text first, or take a screenshot.", bad: true)
		}
		save(text: found.text, html: found.html, app: app, source: source)
	}
	static func save(text raw: String, html: String? = nil, app: String?, source: Source) {
		let pdf =
			app == "com.apple.Preview" || app?.hasPrefix("com.adobe.") == true
			|| source.title?.lowercased().hasSuffix(".pdf") == true
		// Pages in a PDF are only made to look like tables and headings, so their formatting misleads.
		let shaped = Clean.isEditor(app) || pdf ? nil : html.flatMap(Rich.markdown) ?? Rich.table(tabs: raw)
		withPage { page in
			var capture: Capture
			if Clean.isEditor(app) {
				capture = Capture(kind: .code, text: short(raw), page: page, source: source)
			} else if let shaped {
				let blocks = Rich.read(shaped)
				if blocks.count == 1, case .code(let language, let code) = blocks[0] {
					capture = Capture(kind: .code, text: short(code), page: page, source: source, language: language.isEmpty ? nil : language)
				} else {
					capture = Capture(kind: .quote, text: short(shaped), page: page, source: source, rich: true)
				}
			} else {
				capture = Capture(kind: .quote, text: short(Clean.quote(raw, fromPDF: pdf)), page: page, source: source)
			}
			Task { await Store.shared.save(capture) }
		}
	}
	/// Margin keeps up to 20,000 characters of a highlight. Cut between lines, so a table never ends mid-row.
	private static func short(_ text: String) -> String {
		guard text.count > 20_000 else { return text }
		let cut = text.prefix(20_000)
		return String(cut.lastIndex(of: "\n").map { cut[..<$0] } ?? cut)
	}

	private static func shot(markup: Bool) async {
		guard let (png, source) = await picture() else { return }
		withPage { page in
			if markup, let image = NSImage(data: png) {
				Panels.show(MarkupView(png: png, image: image, page: page, source: source))
			} else {
				Task { await Store.shared.save(Capture(kind: .image, text: "", page: page, source: source), image: png) }
			}
		}
	}
	/// From inside Margin, step out of the way first: you want what's behind it.
	static func picture() async -> (Data, Source)? {
		guard CGPreflightScreenCaptureAccess() else {
			Toast.show("Turn on Screen Recording", "Then quit and reopen Margin.", bad: true)
			askScreen()
			return nil
		}
		let mine = NSApp.isActive
		if mine {
			NSApp.hide(nil)
			try? await Task.sleep(for: .milliseconds(450))
		}
		defer { if mine { NSApp.unhide(nil) } }
		let source = Grabber.source()
		return await Grabber.screenshot().map { ($0, source) }
	}

	static func askAccessibility() {
		_ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
	}
	static func askScreen() {
		if !CGRequestScreenCaptureAccess() {
			NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
		}
	}
}
