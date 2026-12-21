import AppKit
import MarginCore
import SwiftUI

/// One mark on a screenshot, in fractions of the picture so it can be drawn at any size.
struct Mark {
	enum Tool: String, CaseIterable { case highlight, pen, box
		var label: String {
			switch self {
			case .highlight: Words.highlight
			case .pen: Words.pen
			case .box: "Box"
			}
		} }
	var tool: Tool
	var points: [CGPoint]

	func draw(_ g: CGContext, _ size: CGSize) {
		let at = points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
		guard let first = at.first, let last = at.last else { return }
		let unit = max(size.width, size.height)
		g.saveGState()
		g.setLineCap(.round)
		g.setLineJoin(.round)
		if tool == .highlight {
			g.setBlendMode(.multiply)
			g.setStrokeColor(CGColor(red: 1, green: 0.878, blue: 0.29, alpha: 1))
			g.setLineWidth(max(14, unit * 0.022))
		} else {
			g.setStrokeColor(CGColor(red: 0.82, green: 0.22, blue: 0.17, alpha: 1))
			g.setLineWidth(max(3, unit * 0.004))
		}
		if tool == .box {
			g.stroke(CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y)))
		} else {
			g.addLines(between: at.count == 1 ? [first, first] : at)
			g.strokePath()
		}
		g.restoreGState()
	}

	static func flatten(_ marks: [Mark], onto png: Data) -> Data? {
		guard !marks.isEmpty else { return png }
		guard let image = NSBitmapImageRep(data: png)?.cgImage,
			let g = CGContext(
				data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
				space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
		else { return nil }
		let size = CGSize(width: image.width, height: image.height)
		g.draw(image, in: CGRect(origin: .zero, size: size))
		// Marks are measured from the top; Core Graphics measures from the bottom.
		g.translateBy(x: 0, y: size.height)
		g.scaleBy(x: 1, y: -1)
		marks.forEach { $0.draw(g, size) }
		return g.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
	}
}

struct MarkupView: View {
	let png: Data
	let image: NSImage
	let page: Page
	let source: Source
	@State private var marks: [Mark] = []
	@State private var live: Mark?
	@State private var tool = Mark.Tool.highlight
	@State private var caption = ""

	private var size: CGSize {
		let limit = CGSize(width: 900, height: 560)
		let scale = min(1, limit.width / max(1, image.size.width), limit.height / max(1, image.size.height))
		return CGSize(width: max(60, image.size.width * scale), height: max(40, image.size.height * scale))
	}

	/// Highlights blend with the text under them; pen and boxes sit on top.
	private func layer(_ wanted: @escaping (Mark.Tool) -> Bool) -> some View {
		Canvas { context, area in
			context.withCGContext { g in
				(marks + (live.map { [$0] } ?? [])).filter { wanted($0.tool) }.forEach { $0.draw(g, area) }
			}
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack {
				Picker("Tool", selection: $tool) {
					ForEach(Mark.Tool.allCases, id: \.self) { Text($0.label) }
				}
				.pickerStyle(.segmented).labelsHidden().fixedSize()
				Button(Words.undo) { _ = marks.popLast() }.keyboardShortcut("z").disabled(marks.isEmpty)
				Spacer()
			}
			Image(nsImage: image).resizable().frame(width: size.width, height: size.height)
				.overlay { layer { $0 == .highlight }.blendMode(.multiply) }
				.overlay { layer { $0 != .highlight } }
				.contentShape(Rectangle())
				.gesture(
					DragGesture(minimumDistance: 0)
						.onChanged { drag in
							let point = CGPoint(
								x: min(1, max(0, drag.location.x / size.width)), y: min(1, max(0, drag.location.y / size.height)))
							live = live.map { Mark(tool: $0.tool, points: $0.points + [point]) } ?? Mark(tool: tool, points: [point])
						}
						.onEnded { _ in
							if let live { marks.append(live) }
							live = nil
						}
				)
				.frame(maxWidth: .infinity)
			TextField(Words.addNote, text: $caption).textFieldStyle(.roundedBorder)
			HStack {
				Text("For \(page.title)").foregroundStyle(.secondary)
				Spacer()
				Button(Words.cancel) { Panels.close() }.keyboardShortcut(.cancelAction)
				Button(Words.save) {
					let capture = Capture(kind: .image, text: caption, page: page, source: source)
					let picture = Mark.flatten(marks, onto: png) ?? png
					Panels.close()
					Task { await Store.shared.save(capture, image: picture) }
				}
				.keyboardShortcut(.defaultAction)
			}
		}
		.padding(16)
		.frame(minWidth: 460)
	}
}
