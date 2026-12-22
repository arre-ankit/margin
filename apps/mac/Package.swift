// swift-tools-version: 6.0
import PackageDescription

let core: Target.Dependency = .product(name: "MarginCore", package: "engine")

let package = Package(
	name: "MarginCapture",
	platforms: [.macOS(.v14)],
	dependencies: [.package(path: "../../packages/engine")],
	targets: [
		// Sources/Shared is a link to packages/engine/Shared, because a package can't list files outside its own folder.
		.executableTarget(
			name: "MarginCapture", dependencies: [core], path: "Sources", sources: ["MarginCapture", "Shared"]),
		.testTarget(name: "MarginCaptureTests", dependencies: [core, "MarginCapture"]),
	],
	swiftLanguageModes: [.v5]
)
