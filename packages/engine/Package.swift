// swift-tools-version: 6.0
import PackageDescription

// Saving, syncing and formatting, used by the Mac and iPhone apps.
// Shared/ holds the screens and words both apps use. Each app compiles those files into itself.
let package = Package(
	name: "MarginEngine",
	platforms: [.macOS(.v14), .iOS("26.0")],
	products: [.library(name: "MarginCore", targets: ["MarginCore"])],
	targets: [
		.target(name: "MarginCore", path: "Core"),
		.testTarget(name: "MarginCoreTests", dependencies: ["MarginCore"]),
	],
	swiftLanguageModes: [.v5]
)
