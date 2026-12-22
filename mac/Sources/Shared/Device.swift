import SwiftUI

#if os(macOS)
	import AppKit
	typealias PlatformImage = NSImage
#else
	import UIKit
	typealias PlatformImage = UIImage
#endif

extension Image {
	init(platform image: PlatformImage) {
		#if os(macOS)
			self.init(nsImage: image)
		#else
			self.init(uiImage: image)
		#endif
	}
}

/// The few things that work differently on a Mac and an iPhone.
@MainActor
enum Device {
	#if os(macOS)
		static let name = "Mac"
		static var isActive: Bool { NSApp.isActive }
		static func copy(_ text: String) {
			NSPasteboard.general.clearContents()
			NSPasteboard.general.setString(text, forType: .string)
		}
		static func open(_ url: URL) { NSWorkspace.shared.open(url) }
	#else
		static var name: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
		static var isActive: Bool { UIApplication.shared.applicationState == .active }
		static func copy(_ text: String) { UIPasteboard.general.string = text }
		static func open(_ url: URL) { UIApplication.shared.open(url) }
	#endif
}
