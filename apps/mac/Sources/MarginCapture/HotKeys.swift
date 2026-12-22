import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
	var key: UInt32
	var modifiers: UInt32
	var label: String

	static let all: [(NSEvent.ModifierFlags, Int, String)] = [
		(.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘"),
	]
	init(_ key: Int, _ label: String) {
		self.key = UInt32(key)
		// Both copies can be open at once, so the development one adds ⇧ to stay out of the way.
		modifiers = UInt32(controlKey | optionKey | (Store.isLocal ? shiftKey : 0))
		self.label = (Store.isLocal ? "⌃⌥⇧" : "⌃⌥") + label
	}
	/// Nil unless ⌃, ⌥ or ⌘ is held, so ordinary typing can never become a shortcut.
	init?(_ event: NSEvent) {
		guard !event.modifierFlags.intersection([.control, .option, .command]).isEmpty else { return nil }
		let held = Self.all.filter { event.modifierFlags.contains($0.0) }
		key = UInt32(event.keyCode)
		modifiers = UInt32(held.reduce(0) { $0 | $1.1 })
		let letter = event.charactersIgnoringModifiers?.uppercased() ?? ""
		guard let scalar = letter.unicodeScalars.first, scalar.value > 32, scalar.value < 0xF700 else { return nil }
		label = held.map(\.2).joined() + letter
	}
}

enum Action: String, CaseIterable, Codable, Identifiable {
	case text, shot, markup, note, page, find
	static let allCases: [Action] = [.text, .shot, .markup, .note, .page] + (Profile.hasFinds ? [.find] : [])
	var id: String { rawValue }
	var title: String {
		switch self {
		case .text: "Save selected text"
		case .shot: "Take a screenshot"
		case .markup: "Screenshot and highlight"
		case .note: Words.addNote
		case .page: "Change page"
		case .find: "Screenshot to \(Kind.find.many)"
		}
	}
	var standard: Shortcut {
		switch self {
		case .text: Shortcut(kVK_ANSI_M, "M")
		case .shot: Shortcut(kVK_ANSI_S, "S")
		case .markup: Shortcut(kVK_ANSI_H, "H")
		case .note: Shortcut(kVK_ANSI_N, "N")
		case .page: Shortcut(kVK_ANSI_P, "P")
		case .find: Shortcut(kVK_ANSI_F, "F")
		}
	}
}

/// System-wide shortcuts. Registering these needs no permission from macOS.
@MainActor
final class HotKeys {
	static let shared = HotKeys()
	var onPress: (Action) -> Void = { _ in }
	private var refs: [EventHotKeyRef] = []

	private init() {
		var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
		InstallEventHandler(
			GetApplicationEventTarget(),
			{ _, event, _ in
				var id = EventHotKeyID()
				GetEventParameter(
					event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
					MemoryLayout<EventHotKeyID>.size, nil, &id)
				let index = Int(id.id)
				MainActor.assumeIsolated {
					if Action.allCases.indices.contains(index) { HotKeys.shared.onPress(Action.allCases[index]) }
				}
				return noErr
			}, 1, &spec, nil, nil)
	}

	/// Returns the actions whose shortcut another app already holds.
	func register(_ shortcuts: [Action: Shortcut]) -> Set<Action> {
		clear()
		var taken: Set<Action> = []
		for (index, action) in Action.allCases.enumerated() {
			guard let s = shortcuts[action] else { continue }
			var ref: EventHotKeyRef?
			let id = EventHotKeyID(signature: 0x4D52_474E, id: UInt32(index))
			let status = RegisterEventHotKey(s.key, s.modifiers, id, GetApplicationEventTarget(), 0, &ref)
			if status == noErr, let ref { refs.append(ref) } else { taken.insert(action) }
		}
		return taken
	}
	func clear() {
		refs.forEach { UnregisterEventHotKey($0) }
		refs = []
	}
}
