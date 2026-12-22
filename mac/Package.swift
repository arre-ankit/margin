// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "MarginCapture",
	platforms: [.macOS(.v14), .iOS("26.0")],
	products: [.library(name: "MarginCore", targets: ["MarginCore"])],
	targets: [
		.target(name: "MarginCore", path: "Sources/MarginCore"),
		// The screens both apps share are compiled straight into each of them. ios/project.yml lists the same folder.
		.executableTarget(
			name: "MarginCapture", dependencies: ["MarginCore"], path: "Sources", sources: ["MarginCapture", "Shared"]),
		.testTarget(name: "MarginCoreTests", dependencies: ["MarginCore", "MarginCapture"]),
	],
	swiftLanguageModes: [.v5]
)
