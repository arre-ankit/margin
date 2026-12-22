import AppKit
import MarginCore
import SwiftUI

/// Click, then press the keys you want.
struct ShortcutField: View {
	let action: Action
	@ObservedObject var store: Store
	@State private var monitor: Any?
	var body: some View {
		HStack {
			Button(monitor == nil ? store.shortcuts[action]?.label ?? "None" : "Press keys…") {
				monitor == nil ? listen() : stop()
			}
			.frame(width: 110, alignment: .leading)
			if store.taken.contains(action) { Text("Used by another app").font(.caption).foregroundStyle(.red) }
		}
		.onDisappear(perform: stop)
	}
	private func listen() {
		// Otherwise pressing a current shortcut would run it instead of recording it.
		HotKeys.shared.clear()
		monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
			if event.keyCode == 53 {
				stop()
			} else if let new = Shortcut(event) {
				store.set(action, new)
				stop()
			}
			return nil
		}
	}
	private func stop() {
		guard let current = monitor else { return }
		NSEvent.removeMonitor(current)
		monitor = nil
		store.registerShortcuts()
	}
}

struct SettingsView: View {
	@ObservedObject private var store = Store.shared
	@ObservedObject private var lock = Lock.shared
	@State private var address = Store.shared.server.absoluteString
	@State private var passcode = Passcode.read() ?? ""
	@State private var saved = Passcode.read() ?? ""
	@State private var error = ""
	@State private var accessible = AXIsProcessTrusted()
	@State private var screen = CGPreflightScreenCaptureAccess()
	private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

	private var changed: Bool { Clean.server(address) != store.server || passcode != saved }

	var body: some View {
		Form {
			Section {
				LabeledContent("Status") { status }
				TextField("Address", text: $address, prompt: Text("margin.example.com")).onSubmit(connect)
				SecureField("Passcode", text: $passcode, prompt: Text("Only needed once Margin is online")).onSubmit(connect)
				if !error.isEmpty { Text(error).foregroundStyle(.red) }
				if changed {
					HStack {
						Spacer()
						Button("Connect", action: connect)
					}
				}
			} header: {
				Text("Sync")
			} footer: {
				Text("Everything is saved on this Mac first, then synced to the website.")
			}
			Section { ThemePicker() }
			Section("Capture") {
				Toggle(isOn: $store.copies) {
					Text("Save what I copy")
					Text("While a page is capturing, each thing you copy is saved to it. Passwords copied from a password manager are skipped.")
				}
				ForEach(Action.allCases) { action in
					LabeledContent(action.title) { ShortcutField(action: action, store: store) }
				}
			}
			Section("Permissions") {
				permission("Accessibility", "Reads the text you've selected in other apps.", accessible, Actions.askAccessibility)
				permission("Screen Recording", "Takes screenshots. Reopen Margin after turning it on.", screen, Actions.askScreen)
			}
			Section(Words.security) {
				Toggle(isOn: Binding(get: { lock.isOn }, set: { on in Task { await lock.set(on) } })) {
					Text("Open with \(Lock.method)")
					Text(
						Lock.available
							? "Asks when Margin opens, after your Mac locks or sleeps, and after 15 minutes away. Capturing keeps working while it's locked."
							: "Set a password for your Mac first.")
				}
				.disabled(!Lock.available)
			}
			Section { Toggle("Open when I log in", isOn: Binding(get: { store.startsAtLogin }, set: { store.startsAtLogin = $0 })) }
		}
		.formStyle(.grouped)
		.scrollContentBackground(.hidden)
		.frame(maxWidth: 680).frame(maxWidth: .infinity)
		.background(Look.ground)
		.navigationTitle("Settings")
		.onReceive(tick) { _ in
			accessible = AXIsProcessTrusted()
			screen = CGPreflightScreenCaptureAccess()
		}
	}
	@ViewBuilder private var status: some View {
		switch store.connection {
		case .unknown: Text("Connecting…")
		case .online: Label("Connected", systemImage: "checkmark.circle.fill")
		case .trouble(let why): Text(why).foregroundStyle(.red).multilineTextAlignment(.trailing)
		}
	}
	private func permission(_ name: String, _ why: String, _ on: Bool, _ ask: @escaping () -> Void) -> some View {
		LabeledContent {
			if on { Label("On", systemImage: "checkmark") } else { Button("Turn on", action: ask) }
		} label: {
			Text(name)
			Text(why)
		}
	}
	private func connect() {
		guard let url = Clean.server(address) else {
			error = "Use an https:// address, or localhost."
			return
		}
		error = ""
		address = url.absoluteString
		saved = passcode
		store.connect(to: url, passcode: passcode)
	}
}
