import MarginCore
import SwiftUI

func rich(_ text: String) -> AttributedString {
	(try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
		?? AttributedString(text)
}

/// Where a capture was taken.
struct SourceLabel: View {
	let e: Entry
	var body: some View {
		if let source = e.meta.source, let label = source.title ?? source.app {
			Group {
				if let url = source.url.flatMap(Paste.link) { Link(label, destination: url) } else { Text(label) }
			}
			.lineLimit(1).font(.system(size: 12)).foregroundStyle(.secondary)
		}
	}
}

/// Pictures, code, drawings, artifacts and links, the same on a page and on the wall.
struct NoteBody: View {
	let e: Entry
	var large = false
	@Binding var showing: Bool
	private var corner: CGFloat { large ? 10 : 6 }
	var body: some View {
		switch e.meta.type {
		case "code":
			VStack(alignment: .leading, spacing: 6) {
				if let language = e.meta.language, language != "Other" { Text(language).font(.caption).foregroundStyle(.secondary) }
				ScrollView(.horizontal) {
					Text(e.body).font(.system(size: 13, design: .monospaced)).lineSpacing(large ? 4 : 1).textSelection(.enabled).fixedSize()
				}
			}
			.padding(large ? 16 : 0).frame(maxWidth: .infinity, alignment: .leading)
			.background(large ? Look.adaptive(0xFFFFFF, 0x0F1413) : .clear, in: RoundedRectangle(cornerRadius: corner))
		case "image", "drawing":
			Button { showing = true } label: { Picture(e: e).clipShape(RoundedRectangle(cornerRadius: corner)) }
				.buttonStyle(.plain).help("Open full size")
		case "ink":
			InkView(strokes: e.meta.strokes ?? [])
		case "artifact" where e.meta.html != nil:
			Button { showing = true } label: {
				HStack {
					Image(systemName: "sparkles.rectangle.stack").font(.title2)
					Text(e.name).fontWeight(.semibold).multilineTextAlignment(.leading)
					Spacer()
					Text("Open").foregroundStyle(.secondary)
				}
				.padding(large ? 16 : 0)
				.background(large ? Look.card : .clear, in: RoundedRectangle(cornerRadius: corner))
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
		default:
			if let url = e.meta.url.flatMap(Paste.link) {
				Link(destination: url) {
					VStack(alignment: .leading) {
						Text(e.name).fontWeight(.semibold)
						Text(url.absoluteString).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
					}
				}
				.buttonStyle(.plain)
			}
		}
	}
}

struct NoteActions: View {
	let e: Entry
	let edit: () -> Void
	let delete: () -> Void
	/// On its own page a note can be merged with its neighbors.
	var onPage = false
	var body: some View {
		Button(Words.edit, action: edit).disabled(e.pending)
		if onPage && Merging.shared.can(e) { Button(Words.mergeWith) { Merging.shared.choose(e) } }
		Button("Copy text") {
			Device.copy([e.extra, e.body].filter { !$0.isEmpty }.joined(separator: "\n\n"))
		}
		.disabled(e.extra.isEmpty && e.body.isEmpty)
		Divider()
		Button("\(Words.delete)…", role: .destructive, action: delete)
	}
}

/// Handwriting made on a PDF page, cropped to what was written.
struct InkView: View {
	let strokes: [Stroke]
	private var box: CGRect {
		let points = strokes.flatMap(\.points).filter { $0.count >= 2 }
		guard let first = points.first else { return .zero }
		return points.reduce(CGRect(x: first[0], y: first[1], width: 0, height: 0)) {
			$0.union(CGRect(x: $1[0], y: $1[1], width: 0.1, height: 0.1))
		}.insetBy(dx: -16, dy: -16)
	}
	var body: some View {
		let box = box
		Canvas { g, size in
			let scale = size.width / max(1, box.width)
			for s in strokes {
				var path = Path()
				path.addLines(s.points.filter { $0.count >= 2 }.map { CGPoint(x: ($0[0] - box.minX) * scale, y: ($0[1] - box.minY) * scale) })
				g.stroke(path, with: .color(color(s.color)), style: StrokeStyle(lineWidth: s.size * 0.8 * scale, lineCap: .round, lineJoin: .round))
			}
		}
		.aspectRatio(max(0.2, box.width / max(1, box.height)), contentMode: .fit)
		.background(.white, in: RoundedRectangle(cornerRadius: 6))
		.accessibilityLabel(Words.drawing)
	}
	private func color(_ hex: String) -> Color {
		let n = UInt32(hex.dropFirst(), radix: 16) ?? 0x1B2422
		return Look.adaptive(n, n)
	}
}

struct Picture: View {
	let e: Entry
	var fill = false
	@State private var image: PlatformImage?
	@State private var failed = false
	var body: some View {
		Group {
			if let image {
				Image(platform: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
			} else {
				Rectangle().fill(Look.sunk).frame(height: 120)
					.overlay { if failed { Text("\(Words.picture) not downloaded yet").font(.caption).foregroundStyle(.secondary) } }
			}
		}
		.accessibilityLabel(e.body.isEmpty ? (e.extra.isEmpty ? Words.picture : e.extra) : e.body)
		.task(id: e.files) {
			image = await Pictures.load(e)
			failed = image == nil
		}
	}
}

struct PendingMark: View {
	var body: some View {
		Image(systemName: "arrow.triangle.2.circlepath").help("Waiting to sync").accessibilityLabel("Waiting to sync")
	}
}
