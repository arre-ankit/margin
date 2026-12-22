import MarginCore
import SwiftUI
import UniformTypeIdentifiers

/// Something arriving from another app, by paste or through the share sheet.
enum Incoming {
	case words(String, html: String?)
	case link(URL, title: String?)
	case picture(Data)
	/// Something that moves: a recording or a GIF, as a file.
	case clip(URL)

	static let types: [UTType] = [.image, .url, .html, .plainText]
	/// Notes have no room for recordings, but finds do.
	static let moving: [UTType] = [.gif, .movie]

	static func read(_ providers: [NSItemProvider], title: String? = nil, words given: String? = nil, clips: Bool = false) async -> [Incoming] {
		var words: String?
		var html: String?
		var link: URL?
		var out: [Incoming] = []
		for p in providers {
			if clips, let type = moving.first(where: { p.hasItemConformingToTypeIdentifier($0.identifier) }), let file = await file(p, type) {
				out.append(.clip(file))
				continue
			}
			if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
				if let picture = await data(p, .image).flatMap(small) { out.append(.picture(picture)) }
				continue
			}
			if html == nil, let found = await data(p, .html) { html = String(data: found, encoding: .utf8) }
			if p.hasItemConformingToTypeIdentifier(UTType.url.identifier), let found = await url(p), found.scheme?.hasPrefix("http") == true {
				link = found
			}
			if words == nil { words = await string(p) }
		}
		// Some apps only put the text beside the attachments.
		if words == nil, out.isEmpty { words = given }
		if words == nil, let html, let made = Rich.markdown(html: html) { words = made }
		if let text = words?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, text != link?.absoluteString {
			if link == nil, let only = Paste.link(text) { out.append(.link(only, title: title)) } else {
				out.append(.words(text, html: html))
				return out + (link.map { [.link($0, title: title)] } ?? [])
			}
		} else if let link {
			out.append(.link(link, title: title))
		}
		return out
	}

	/// One capture per thing. Words shared together with their page's address become one note that remembers it.
	static func captures(_ all: [Incoming], page: Page?, own: String = "") -> [(Capture, Data?)] {
		let mine = own.trimmingCharacters(in: .whitespacesAndNewlines)
		var source: Source?
		if all.contains(where: { if case .words = $0 { true } else { false } }) {
			for case .link(let url, let title) in all { source = Source(title: title ?? url.host(), url: url.absoluteString) }
		}
		var first = true
		return all.compactMap { item in
			var capture: Capture
			var picture: Data?
			switch item {
			case .words(let text, let html): capture = .words(text, html: html, page: page, source: source)
			case .link(let url, let title):
				if source != nil { return nil }
				capture = Capture(kind: .link, text: title ?? url.host() ?? url.absoluteString, page: page, url: url.absoluteString)
			case .picture(let data):
				capture = Capture(kind: .image, text: first ? mine : "", page: page)
				picture = data
			case .clip(let file):
				// Only a GIF's first picture fits in a note.
				guard Clip.isGIF(file), let still = (try? Data(contentsOf: file)).flatMap(small) else { return nil }
				capture = Capture(kind: .image, text: first ? mine : "", page: page)
				picture = still
			}
			if first && capture.kind != .image { capture.own = mine.isEmpty ? nil : mine }
			first = false
			return (capture, picture)
		}
	}

	/// What to keep of it as a find. Many words taken from a page are kept themselves; a few are just the page.
	static func finds(_ all: [Incoming]) -> [FindDraft] {
		var source: Source?
		for case .link(let url, let title) in all { source = Source(title: title ?? url.host(), url: url.absoluteString) }
		let text = all.lazy.compactMap { if case .words(let text, _) = $0 { text } else { nil } }.first
		if let source, let text { return [FindDraft(thing: text.count > 280 ? .words(text) : .link(source.url!), source: text.count > 280 ? source : nil)] }
		return all.compactMap { item in
			switch item {
			case .words(let text, _): FindDraft.text(text).map { FindDraft(thing: $0) }
			case .link(let url, _): FindDraft(thing: .link(url.absoluteString))
			case .picture(let data): FindDraft(thing: .picture(data))
			case .clip(let file): FindDraft(thing: .clip(file))
			}
		}
	}

	/// Phone photos are far bigger than a note needs. This keeps text readable at a fraction of the size.
	static func small(_ data: Data) -> Data? {
		let options: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceThumbnailMaxPixelSize: 2400,
		]
		guard let source = CGImageSourceCreateWithData(data as CFData, nil),
			let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
		else { return nil }
		return UIImage(cgImage: image).jpegData(compressionQuality: 0.85)
	}

	private static func data(_ p: NSItemProvider, _ type: UTType) async -> Data? {
		guard p.hasItemConformingToTypeIdentifier(type.identifier) else { return nil }
		return await withCheckedContinuation { done in
			_ = p.loadDataRepresentation(for: type) { data, _ in done.resume(returning: data) }
		}
	}
	/// The file only exists while it's being handed over, so it's copied.
	private static func file(_ p: NSItemProvider, _ type: UTType) async -> URL? {
		await withCheckedContinuation { done in
			_ = p.loadFileRepresentation(for: type) { url, _, _ in
				let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(url?.pathExtension ?? "mov")")
				done.resume(returning: url.flatMap { (try? FileManager.default.copyItem(at: $0, to: copy)) == nil ? nil : copy })
			}
		}
	}
	/// Apps offer text as a string, as a file of text, or as a styled string. Try each.
	private static func string(_ p: NSItemProvider) async -> String? {
		if p.canLoadObject(ofClass: String.self) {
			let text = await withCheckedContinuation { done in
				_ = p.loadObject(ofClass: String.self) { text, _ in done.resume(returning: text) }
			}
			if let text { return text }
		}
		for type in [UTType.utf8PlainText, .plainText, .text] where p.hasItemConformingToTypeIdentifier(type.identifier) {
			let item = try? await p.loadItem(forTypeIdentifier: type.identifier)
			switch item {
			case let text as String: return text
			case let text as NSAttributedString: return text.string
			case let data as Data: if let text = String(data: data, encoding: .utf8) { return text }
			case let file as URL where file.isFileURL: if let text = try? String(contentsOf: file, encoding: .utf8) { return text }
			default: break
			}
		}
		return nil
	}
	private static func url(_ p: NSItemProvider) async -> URL? {
		await withCheckedContinuation { done in _ = p.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) } }
	}
}
