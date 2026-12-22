import SwiftUI

/// Light or dark. Follows your device until you choose.
@MainActor
final class Theme: ObservableObject {
	enum Choice: String, CaseIterable {
		case auto, light, dark
		var name: String {
			switch self {
			case .auto: Words.automatic
			case .light: Words.light
			case .dark: Words.dark
			}
		}
		var scheme: ColorScheme? {
			switch self {
			case .auto: nil
			case .light: .light
			case .dark: .dark
			}
		}
	}
	static let shared = Theme()
	@Published var choice = Choice(rawValue: Profile.defaults.string(forKey: "theme") ?? "") ?? .auto {
		didSet {
			Profile.defaults.set(choice.rawValue, forKey: "theme")
			apply()
		}
	}
	/// On the Mac this also covers the menu bar's panels. The iPhone app sets it on its one window.
	func apply() {
		#if os(macOS)
			NSApp.appearance = choice.scheme.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
		#endif
	}
}

struct ThemeButton: View {
	@Environment(\.colorScheme) private var scheme
	var body: some View {
		let dark = scheme == .dark
		Button(dark ? Words.lightMode : Words.darkMode, systemImage: dark ? "sun.max" : "moon") { Theme.shared.choice = dark ? .light : .dark }
			.help(dark ? Words.lightMode : Words.darkMode)
	}
}

struct ThemePicker: View {
	@ObservedObject private var theme = Theme.shared
	var body: some View {
		Picker(Words.appearance, selection: $theme.choice) { ForEach(Theme.Choice.allCases, id: \.self) { Text($0.name) } }
	}
}
