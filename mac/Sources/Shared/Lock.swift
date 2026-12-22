import LocalAuthentication
import SwiftUI

/// Keeps the library behind Touch ID or Face ID. Captures still work while it's locked: they only add things.
@MainActor
final class Lock: ObservableObject {
	static let shared = Lock()
	/// Long enough to answer a message, short enough for walking away.
	nonisolated static let patience: TimeInterval = 15 * 60

	@Published private(set) var locked: Bool
	@Published private(set) var trouble = ""
	@Published private(set) var isOn: Bool
	private var asking = false
	/// Cancelling brings Margin back to the front, which mustn't ask all over again.
	private var declined = false
	private var leftAt: Date?

	private init() {
		// On for the real Margin. The development copy starts unlocked, so testing isn't a chore.
		let on = Profile.defaults.object(forKey: "lock") as? Bool ?? !Store.isLocal
		isOn = on
		// Before you've signed in there's nothing to keep private yet.
		locked = on && Self.available && (Store.isLocal || Passcode.read() != nil)
		#if os(macOS)
			let away = NSWorkspace.shared.notificationCenter
			for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
				away.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Lock.shared.lock() } }
			}
			DistributedNotificationCenter.default().addObserver(
				forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
			) { _ in MainActor.assumeIsolated { Lock.shared.lock() } }
		#endif
	}

	/// Touch ID, an Apple Watch, or the Mac's password. False only if this Mac has no password at all.
	static var available: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }
	static var kind: LABiometryType {
		let context = LAContext()
		return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) ? context.biometryType : .none
	}
	static var method: String {
		switch kind {
		case .touchID: "Touch ID"
		case .faceID: "Face ID"
		default: Device.name == "Mac" ? "your Mac password" : "your passcode"
		}
	}
	static var symbol: String { kind == .touchID ? "touchid" : kind == .faceID ? "faceid" : "lock" }

	nonisolated static func expired(leftAt: Date?, now: Date) -> Bool {
		leftAt.map { now.timeIntervalSince($0) >= patience } ?? false
	}

	func lock() {
		if isOn && Self.available {
			locked = true
			declined = false
		}
	}
	func left() { leftAt = Date() }
	func returned() {
		if Self.expired(leftAt: leftAt, now: Date()) { lock() }
		leftAt = nil
	}

	private func ask(_ reason: String) async -> Bool {
		guard !asking else { return false }
		asking = true
		defer { asking = false }
		trouble = ""
		do {
			return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
		} catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
			return false
		} catch {
			trouble = error.localizedDescription
			return false
		}
	}
	@discardableResult
	func unlock() async -> Bool {
		if !locked { return true }
		if await ask("open your notes") { locked = false } else { declined = true }
		return !locked
	}
	/// Asks without being told to, but only once each time it locks.
	func greet() async {
		if locked && !declined { await unlock() }
	}
	/// Turning it off needs the same proof as getting in.
	func set(_ on: Bool) async {
		if !on, await !ask("stop locking \(Store.name)") { return objectWillChange.send() }
		isOn = on
		Profile.defaults.set(on, forKey: "lock")
	}
}

struct LockView: View {
	@ObservedObject private var lock = Lock.shared
	var body: some View {
		VStack(spacing: 18) {
			Image(systemName: Lock.symbol).font(.system(size: 44)).foregroundStyle(.secondary)
			Text("\(Store.name) is locked").font(Look.book(26))
			Button("Open with \(Lock.method)") { Task { await lock.unlock() } }.buttonStyle(MarkerButton())
				.keyboardShortcut(.defaultAction)
			if !lock.trouble.isEmpty { Text(lock.trouble).foregroundStyle(.secondary) }
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(Look.ground)
		.navigationTitle(Store.name)
		.task { if Device.isActive { await lock.greet() } }
	}
}
