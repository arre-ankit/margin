import MarginCore
import SwiftUI

@main
struct MarginApp: App {
	@Environment(\.scenePhase) private var phase
	@ObservedObject private var lock = Lock.shared
	@ObservedObject private var theme = Theme.shared
	@StateObject private var toast = ToastModel.shared

	init() { Store.shared.start() }

	var body: some Scene {
		WindowGroup {
			Group { if lock.locked { LockView() } else { RootView() } }
				.overlay {
					// Keeps your notes out of the app switcher.
					if phase != .active && lock.isOn { Look.ground.ignoresSafeArea() }
				}
				.overlay(alignment: .top) { ToastView(model: toast) }
				.tint(Look.adaptive(0x1F55B8, 0xA3C1FF))
				.preferredColorScheme(theme.choice.scheme)
		}
		.onChange(of: phase) { _, now in
			switch now {
			case .active:
				lock.returned()
				Store.shared.reloadPage()
				Task {
					await lock.greet()
					await Store.shared.sync()
				}
			case .background: lock.left()
			default: break
			}
		}
	}
}

/// The iPhone's version of the Mac's corner message. Same name, so the shared code can use either.
@MainActor
enum Toast {
	static func show(_ title: String, _ detail: String, bad: Bool = false) { ToastModel.shared.show(title, detail, bad) }
}

@MainActor
final class ToastModel: ObservableObject {
	static let shared = ToastModel()
	struct Message: Equatable {
		let title: String, detail: String, bad: Bool
	}
	@Published var message: Message?
	private var hide: Task<Void, Never>?
	func show(_ title: String, _ detail: String, _ bad: Bool) {
		message = Message(title: title, detail: detail, bad: bad)
		UIAccessibility.post(notification: .announcement, argument: "\(title). \(detail)")
		UINotificationFeedbackGenerator().notificationOccurred(bad ? .error : .success)
		hide?.cancel()
		hide = Task {
			try? await Task.sleep(for: .seconds(bad ? 5 : 2.2))
			if !Task.isCancelled { message = nil }
		}
	}
}

struct ToastView: View {
	@ObservedObject var model: ToastModel
	var body: some View {
		ZStack {
			if let m = model.message {
				HStack(spacing: 12) {
					Image(systemName: m.bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(m.bad ? .red : Look.marker)
					VStack(alignment: .leading, spacing: 1) {
						Text(m.title).font(.subheadline.weight(.semibold))
						Text(m.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
					}
				}
				.padding(.horizontal, 18).padding(.vertical, 12)
				.glassEffect()
				.padding(.horizontal, 20).padding(.top, 6)
				.transition(.move(edge: .top).combined(with: .opacity))
				.onTapGesture { model.message = nil }
			}
		}
		.animation(.snappy, value: model.message)
	}
}

/// First launch: one field, and you're in.
struct WelcomeView: View {
	let done: () -> Void
	@State private var passcode = ""
	@State private var trouble = ""
	@State private var busy = false
	@FocusState private var typing: Bool
	var body: some View {
		VStack(alignment: .leading, spacing: 20) {
			Spacer()
			Text(Store.name).font(Look.book(44))
			Text("Enter your passcode once to bring your notes to this \(Device.name).").font(.title3).foregroundStyle(.secondary)
			SecureField("Passcode", text: $passcode).textContentType(.password).font(.title3).focused($typing).submitLabel(.go).onSubmit(enter)
				.padding(16).background(Look.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
			if !trouble.isEmpty { Text(trouble).foregroundStyle(.red) }
			Button(action: enter) { Text(busy ? "Opening…" : "Open").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }
				.buttonStyle(.glassProminent).foregroundStyle(passcode.isEmpty || busy ? Color.secondary : Look.ground).disabled(passcode.isEmpty || busy)
			Spacer()
			Spacer()
		}
		.padding(28).frame(maxWidth: 480).frame(maxWidth: .infinity)
		.background(Look.ground)
		.onAppear { typing = true }
	}
	private func enter() {
		guard !busy, !passcode.isEmpty else { return }
		busy = true
		trouble = ""
		let typed = passcode
		Task {
			defer { busy = false }
			do {
				_ = try await API(base: Store.shared.server, passcode: { typed }).send("/session")
				Store.shared.connect(to: Store.shared.server, passcode: typed)
				done()
			} catch { trouble = error.localizedDescription }
		}
	}
}
