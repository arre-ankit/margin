// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "MarginCapture",
	platforms: [.macOS(.v14)],
	targets: [
		.target(name: "MarginCore"),
		.executableTarget(name: "MarginCapture", dependencies: ["MarginCore"]),
		.testTarget(name: "MarginCoreTests", dependencies: ["MarginCore", "MarginCapture"]),
	],
	swiftLanguageModes: [.v5]
)
