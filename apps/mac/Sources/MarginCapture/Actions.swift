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
		case .find: grab(find)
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
		withPage { page in
			let capture = Capture.words(raw, html: html, isCode: Clean.isEditor(app), isPDF: pdf, page: page, source: source)
			Task { await Store.shared.save(capture) }
		}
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
	private static func find() async {
		guard let (png, source) = await picture() else { return }
		Panels.show(FindSheet(draft: FindDraft(thing: .picture(png), source: source), close: Panels.close))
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
