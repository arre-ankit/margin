import SwiftUI
import WebKit

#if os(macOS)
	typealias PlatformViewRepresentable = NSViewRepresentable
#else
	typealias PlatformViewRepresentable = UIViewRepresentable
#endif

/// A pasted artifact runs here with no address of its own, so it can't reach Margin or your sign-in.
struct ArtifactView: PlatformViewRepresentable {
	let html: String
	func makeCoordinator() -> Guard { Guard() }
	#if os(macOS)
		func makeNSView(context: Context) -> WKWebView { make(context) }
		func updateNSView(_ view: WKWebView, context: Context) {}
	#else
		func makeUIView(context: Context) -> WKWebView { make(context) }
		func updateUIView(_ view: WKWebView, context: Context) {}
	#endif
	private func make(_ context: Context) -> WKWebView {
		let config = WKWebViewConfiguration()
		config.websiteDataStore = .nonPersistent()
		let view = WKWebView(frame: .zero, configuration: config)
		view.navigationDelegate = context.coordinator
		view.loadHTMLString(html, baseURL: nil)
		return view
	}
	@MainActor final class Guard: NSObject, WKNavigationDelegate {
		func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
			guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
			if url.scheme == "https" || url.scheme == "http" { Device.open(url) }
			return url.scheme == "about" ? .allow : .cancel
		}
	}
}
