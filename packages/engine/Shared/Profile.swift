import Foundation
import MarginCore
import Security

/// Which Margin this is: the real one or the development copy. Everything they keep is separate.
enum Profile {
	private static func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
	/// "Margin", or "Margin Local" for the development copy.
	static let name = info("CFBundleName") ?? "Margin"
	static let isLocal = info("MarginLocal") == "YES" || Bundle.main.bundleIdentifier?.hasSuffix(".local") == true
	/// Finds are still being tried out, so only the development copy shows them. The website does the same in app.tsx.
	static let hasFinds = isLocal
	/// A separate, empty library for trying things out: MARGIN_PROFILE=test
	private static let trial = ProcessInfo.processInfo.environment["MARGIN_PROFILE"]
	static let id = trial ?? (isLocal ? "local" : nil)
	/// On iPhone the app and its share sheet are separate programs, and meet in this folder.
	private static let group = info("MarginGroup")

	nonisolated(unsafe) static let defaults: UserDefaults =
		(group ?? trial.map { "app.margin.capture.\($0)" }).flatMap { UserDefaults(suiteName: $0) } ?? .standard
	static let home: URL = {
		let base =
			group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
			?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
		return base.appendingPathComponent("Margin Capture" + (id.map { " (\($0))" } ?? ""))
	}()
	static var outbox: URL { home.appendingPathComponent("Outbox") }
	static var library: URL { home.appendingPathComponent("library.json") }

	static let builtInServer = info("MarginServer").flatMap(Clean.server) ?? URL(string: "http://localhost:5173")!
	static var server: URL { defaults.string(forKey: "server").flatMap(Clean.server) ?? builtInServer }

	static func load<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
		defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
	}
}

enum Passcode {
	private static var query: [CFString: Any] {
		[
			kSecClass: kSecClassGenericPassword, kSecAttrService: "Margin Capture" + (Profile.id ?? ""),
			kSecAttrAccount: "passcode",
		]
	}
	static func read() -> String? {
		var out: AnyObject?
		var ask = query
		ask[kSecReturnData] = true
		guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
		return String(decoding: data, as: UTF8.self)
	}
	static func save(_ value: String) {
		SecItemDelete(query as CFDictionary)
		guard !value.isEmpty else { return }
		var add = query
		add[kSecValueData] = Data(value.utf8)
		SecItemAdd(add as CFDictionary, nil)
	}
}
