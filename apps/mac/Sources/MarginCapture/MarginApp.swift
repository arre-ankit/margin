import AppKit
import MarginCore
import SwiftUI

@main
struct MarginApp: App {
	@NSApplicationDelegateAdaptor private var delegate: AppDelegate
	@ObservedObject private var store = Store.shared

	var body: some Scene {
		Window(Store.name, id: "main") { RootView().frame(minWidth: 760, minHeight: 480) }
			.defaultSize(width: 1220, height: 800)
			.commands {
				CommandGroup(replacing: .newItem) {
					Button("\(Words.new) \(Kind.page.one.lowercased())…") { store.creating = .page }.keyboardShortcut("n")
					if Profile.hasFinds {
						Button("\(Words.saveFind)…") { store.saving = FindDraft() }.keyboardShortcut("n", modifiers: [.command, .shift])
					}
				}
				CommandGroup(replacing: .appSettings) {
					Button("Settings…") { store.go(.settings) }.keyboardShortcut(",")
				}
				CommandGroup(after: .textEditing) {
					Button("Search") {
						if !store.onFinds { store.go(.everything) } else if !store.path.isEmpty { store.go(store.route) }
						store.searching += 1
					}
					.keyboardShortcut("f")
				}
				CommandGroup(before: .sidebar) {
					Button(Words.everything) { store.go(.everything) }.keyboardShortcut("1")
					ForEach(Array(Kind.all.enumerated()), id: \.element) { i, kind in
						Button(kind.many) { store.go(.kind(kind.id)) }
							.keyboardShortcut(KeyEquivalent(Character("\(i + 2)")))
					}
					Button(Words.history) { store.go(.history) }.keyboardShortcut("6")
					if Profile.hasFinds { Button(Kind.find.many) { store.go(.finds("")) }.keyboardShortcut("0") }
					Divider()
					Button("Sync now") { Task { await store.sync() } }.keyboardShortcut("r")
					Divider()
				}
				CommandMenu("Capture") {
					ForEach(Action.allCases) { action in
						Button("\(action.title)   \(store.shortcuts[action]?.label ?? "")") { Actions.run(action) }
					}
					Divider()
					Button("Stop capturing") { store.stopCapturing() }.disabled(store.page == nil)
				}
			}
	}
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
	private var item: NSStatusItem!
	static var openMain: () -> Void = {}

	func applicationDidFinishLaunching(_ note: Notification) {
		item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
		item.button?.image = NSImage(systemSymbolName: Store.isLocal ? "hammer" : "highlighter", accessibilityDescription: Store.name)
		let menu = NSMenu()
		menu.delegate = self
		item.menu = menu
		HotKeys.shared.onPress = { Actions.run($0) }
		Theme.shared.apply()
		Store.shared.start()
		Clipboard.shared.reset()
		NSApp.servicesProvider = self
		NSUpdateDynamicServices()
	}
	func applicationDidBecomeActive(_ note: Notification) {
		Lock.shared.returned()
		Task {
			if NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { await Lock.shared.greet() }
			await Store.shared.sync()
		}
	}
	func applicationDidResignActive(_ note: Notification) { Lock.shared.left() }
	/// Closing the window leaves the shortcuts working from the menu bar.
	func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }

	func menuNeedsUpdate(_ menu: NSMenu) {
		let store = Store.shared
		menu.removeAllItems()
		func add(_ title: String, _ action: Selector?, _ value: Any? = nil, on: Bool = false) {
			let row = NSMenuItem(title: title, action: action, keyEquivalent: "")
			row.target = self
			row.representedObject = value
			row.state = on ? .on : .off
			menu.addItem(row)
		}
		add("Open \(Store.name)", #selector(openWindow))
		menu.addItem(.separator())
		menu.addItem(.sectionHeader(title: store.page == nil ? "Not capturing" : "Capturing to"))
		for page in store.recent where !Lock.shared.locked { add(page.title, #selector(switchPage(_:)), page, on: page.id == store.page?.id) }
		if store.page != nil { add("Stop capturing", #selector(stop)) }
		add("Save what I copy", #selector(toggleCopies), on: store.copies)
		menu.addItem(.separator())
		for action in Action.allCases {
			add("\(action.title)   \(store.shortcuts[action]?.label ?? "")", #selector(pick(_:)), action)
		}
		menu.addItem(.separator())
		menu.addItem(NSMenuItem(title: "Quit \(Store.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
	}
	@objc private func openWindow() {
		Self.openMain()
		NSApp.activate(ignoringOtherApps: true)
	}
	@objc private func pick(_ row: NSMenuItem) {
		guard let action = row.representedObject as? Action else { return }
		// Let the menu close and the app underneath take focus back first.
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { Actions.run(action) }
	}
	@objc private func switchPage(_ row: NSMenuItem) {
		if let page = row.representedObject as? Page { Store.shared.capture(to: page) }
	}
	@objc private func stop() { Store.shared.stopCapturing() }
	@objc private func toggleCopies() { Store.shared.copies.toggle() }

	/// Right-click › Services › Save to Margin. macOS hands over the text itself, so this needs no permission.
	@objc func saveToMargin(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
		guard let text = board.string(forType: .string), !text.isEmpty else { return }
		Actions.save(text: text, html: Grabber.formatted(board), app: Grabber.front?.bundleIdentifier, source: Grabber.source())
	}
}
