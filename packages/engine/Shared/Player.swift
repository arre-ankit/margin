import MarginCore
import SwiftUI
import WebKit

/// A playing video: where it is, and a way to move it.
@MainActor
final class Playback: ObservableObject {
	/// Whole seconds, so what shows it only redraws when it changes.
	@Published fileprivate(set) var time: Double = 0
	@Published fileprivate(set) var trouble = ""
	var onPlay: () -> Void = {}
	var onEnd: () -> Void = {}
	fileprivate weak var view: WKWebView?
	/// What a note saved now is marked with. Nothing until the video has been played.
	var stamp: Double? { time >= 1 ? time : nil }
	func seek(_ t: Double) { view?.evaluateJavaScript("seek(\(Int(t)))") }
	func pause() { view?.evaluateJavaScript("player?.pauseVideo?.()") }
}

/// YouTube's own player. It gets nothing from Margin but the video's id.
struct VideoPlayer: PlatformViewRepresentable {
	let id: String
	let playback: Playback
	func makeCoordinator() -> Listener { Listener(playback) }
	#if os(macOS)
		func makeNSView(context: Context) -> WKWebView { make(context) }
		func updateNSView(_ view: WKWebView, context: Context) {}
		static func dismantleNSView(_ view: WKWebView, coordinator: Listener) { stop(view) }
	#else
		func makeUIView(context: Context) -> WKWebView { make(context) }
		func updateUIView(_ view: WKWebView, context: Context) {}
		static func dismantleUIView(_ view: WKWebView, coordinator: Listener) { stop(view) }
	#endif
	private static func stop(_ view: WKWebView) {
		view.configuration.userContentController.removeAllScriptMessageHandlers()
		view.loadHTMLString("", baseURL: nil)
	}
	private func make(_ context: Context) -> WKWebView {
		let config = WKWebViewConfiguration()
		config.websiteDataStore = .nonPersistent()
		config.mediaTypesRequiringUserActionForPlayback = []
		#if os(iOS)
			config.allowsInlineMediaPlayback = true
		#endif
		config.preferences.isElementFullscreenEnabled = true
		config.userContentController.add(context.coordinator, name: "margin")
		let view = WKWebView(frame: .zero, configuration: config)
		view.navigationDelegate = context.coordinator
		view.uiDelegate = context.coordinator
		#if os(iOS)
			view.isOpaque = false
			view.backgroundColor = .black
			view.scrollView.isScrollEnabled = false
		#else
			// Otherwise it flashes white while the player loads.
			view.setValue(false, forKey: "drawsBackground")
		#endif
		playback.view = view
		guard id.range(of: #"^[\w-]{11}$"#, options: .regularExpression) != nil else { return view }
		// YouTube only plays inside an app that says who it is, by its bundle id.
		let me = "https://" + (Bundle.main.bundleIdentifier ?? "app.margin").lowercased()
		view.loadHTMLString(Self.page.replacingOccurrences(of: "VIDEO", with: id).replacingOccurrences(of: "ORIGIN", with: me), baseURL: URL(string: me))
		return view
	}
	private static let page = """
		<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
		<meta name="referrer" content="strict-origin-when-cross-origin">
		<style>html,body{margin:0;height:100%;background:#000}#p{position:absolute;inset:0;width:100%;height:100%;border:0}</style>
		<div id="p"></div>
		<script>
		let player, wanted = null;
		const tell = (m) => webkit.messageHandlers.margin.postMessage(m);
		function onYouTubeIframeAPIReady() {
			player = new YT.Player('p', { videoId: 'VIDEO', host: 'https://www.youtube-nocookie.com',
				playerVars: { playsinline: 1, rel: 0, origin: 'ORIGIN' },
				events: {
					onReady: () => { if (wanted !== null) seek(wanted) },
					onStateChange: (e) => tell({ state: e.data }),
					onError: (e) => tell({ error: e.data }) } });
		}
		function seek(t) { if (player?.seekTo) { player.seekTo(t, true); player.playVideo() } else wanted = t }
		setInterval(() => { if (player?.getCurrentTime) tell({ time: player.getCurrentTime() || 0 }) }, 500);
		</script>
		<script src="https://www.youtube.com/iframe_api" onerror="tell({ error: 0 })"></script>
		"""

	@MainActor final class Listener: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
		private let playback: Playback
		init(_ playback: Playback) { self.playback = playback }
		func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
			guard let said = message.body as? [String: Any] else { return }
			if let time = said["time"] as? Double, time.rounded(.down) != playback.time { playback.time = time.rounded(.down) }
			if let error = said["error"] as? Int {
				playback.trouble = error == 0 ? "The video needs a connection." : "This video can't play here. Use \(Words.openOriginal)."
			}
			switch said["state"] as? Int {
			case 1:
				playback.trouble = ""
				playback.onPlay()
			case 0: playback.onEnd()
			default: break
			}
		}
		func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
			guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
			Device.open(url)
			return .cancel
		}
		/// "Watch on YouTube" asks for a new window.
		func webView(
			_ view: WKWebView, createWebViewWith config: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures
		) -> WKWebView? {
			if let url = action.request.url, url.scheme == "https" { Device.open(url) }
			return nil
		}
	}
}

/// Under the player: what a note saved now will be marked with.
struct StampLabel: View {
	@ObservedObject var playback: Playback
	var body: some View {
		Text(
			!playback.trouble.isEmpty
				? playback.trouble : playback.stamp.map { "Notes you save now are marked \(clock($0))." } ?? "Play it, and your notes keep the time."
		)
		.font(.footnote).monospacedDigit().foregroundStyle(.secondary)
	}
}

/// To watch, Watching, Done.
struct WatchPicker: View {
	let e: Entry
	var body: some View {
		Picker("Watching", selection: Binding(get: { e.watch }, set: { new in Task { await Store.shared.edit(e, ["meta": ["watch": new]]) } })) {
			ForEach(Words.watch, id: \.id) { Text($0.label).tag($0.id) }
		}
		.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(e.pending)
	}
}

/// Shows all videos, or only those you're at one stage with.
struct WatchFilter: View {
	@Binding var only: String
	var body: some View {
		Picker("Show", selection: $only) {
			Text(Words.all).tag("")
			ForEach(Words.watch, id: \.id) { Text($0.label).tag($0.id) }
		}
		.pickerStyle(.segmented).labelsHidden()
	}
}

extension Entry {
	/// "3Blue1Brown · 18:40 · Watching · Machine learning · 2 notes"
	@MainActor var detail: String {
		let n = Store.shared.noteCount(id)
		return [
			meta.author ?? Kind.of(kind).one, meta.length.map(clock), kind == "video" ? Words.watch.first { $0.id == watch }?.label : nil,
			meta.difficulty, kind == "problem" ? againText : nil, topic, n > 0 ? (n == 1 ? "1 note" : "\(n) notes") : nil,
		].compactMap { $0 }.joined(separator: " · ")
	}
}

/// A chapter of a video. Press it to go there.
struct MarkRow: View {
	let mark: VideoMark
	let go: () -> Void
	var body: some View {
		Button(action: go) {
			VStack(alignment: .leading, spacing: 11) {
				Divider()
				HStack(alignment: .firstTextBaseline, spacing: 14) {
					Text(clock(mark.t)).font(.footnote).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 40, alignment: .leading)
					Text(mark.title).font(Look.book(18, .regular)).multilineTextAlignment(.leading)
					Spacer(minLength: 0)
				}
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain).accessibilityHint("Plays from here")
	}
}
