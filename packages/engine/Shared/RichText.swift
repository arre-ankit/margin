import MarginCore
import SwiftUI

/// Draws Markdown with its shape: tables, lists, headings, code and pictures.
struct RichText: View {
	let blocks: [Rich.Block]
	var size: CGFloat = 14
	/// The book's voice is set in a serif; yours isn't.
	var serif = false

	init(_ markdown: String, size: CGFloat = 14, serif: Bool = false) {
		blocks = Rich.read(markdown)
		self.size = size
		self.serif = serif
	}
	private init(blocks: [Rich.Block], size: CGFloat, serif: Bool) {
		self.blocks = blocks
		self.size = size
		self.serif = serif
	}

	private func font(_ scale: CGFloat = 1, _ weight: Font.Weight = .regular) -> Font {
		.system(size: size * scale, weight: weight, design: serif ? .serif : .default)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: size * 0.75) {
			ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in draw(block) }
		}
		.textSelection(.enabled)
	}

	@ViewBuilder private func draw(_ block: Rich.Block) -> some View {
		switch block {
		case .heading(let level, let text):
			line(text, font(level <= 2 ? 1.2 : 1.05, .semibold)).padding(.top, size * 0.3).accessibilityAddTraits(.isHeader)
		case .paragraph(let text):
			line(text, font())
		case .list(let items):
			VStack(alignment: .leading, spacing: size * 0.35) {
				ForEach(Array(items.enumerated()), id: \.offset) { _, item in
					HStack(alignment: .firstTextBaseline, spacing: 8) {
						Text(item.mark).font(font()).monospacedDigit().foregroundStyle(.secondary)
						line(item.text, font())
					}
					.padding(.leading, CGFloat(item.depth) * 20)
				}
			}
		case .table(let head, let rows): TableView(head: head, rows: rows, size: min(size, 15))
		case .code(let language, let text):
			VStack(alignment: .leading, spacing: 6) {
				if !language.isEmpty { Text(language).font(.caption).foregroundStyle(.secondary) }
				ScrollView(.horizontal) { Text(text).font(.system(size: 13, design: .monospaced)).lineSpacing(3).fixedSize() }
			}
			.padding(12).frame(maxWidth: .infinity, alignment: .leading)
			.background(Look.sunk, in: RoundedRectangle(cornerRadius: 8))
		case .quote(let inner):
			AnyView(RichText(blocks: inner, size: size, serif: serif)).padding(.leading, 18).foregroundStyle(.secondary)
		case .picture(let alt, let url):
			AsyncImage(url: url) { $0.resizable().aspectRatio(contentMode: .fit) } placeholder: { Look.sunk.frame(height: 80) }
				.clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityLabel(alt)
		case .rule: Divider()
		}
	}
	private func line(_ text: String, _ font: Font) -> some View {
		Text(rich(text)).font(font).lineSpacing(size * 0.3).fixedSize(horizontal: false, vertical: true)
	}
}

private struct TableView: View {
	let head: [String]
	let rows: [[String]]
	let size: CGFloat
	var body: some View {
		// Up to four columns share the width and wrap. More than that would be unreadable, so they scroll.
		if head.count <= 4 { grid } else { ScrollView(.horizontal) { grid.frame(width: CGFloat(head.count) * 150) } }
	}
	private var grid: some View {
		Grid(alignment: .topLeading, horizontalSpacing: 22, verticalSpacing: 9) {
			if head.contains(where: { !$0.isEmpty }) {
				row(head, .semibold).foregroundStyle(.secondary)
				Divider()
			}
			ForEach(Array(rows.enumerated()), id: \.offset) { i, cells in
				row(cells, .regular)
				if i < rows.count - 1 { Divider().opacity(0.6) }
			}
		}
		.padding(.vertical, 4)
	}
	private func row(_ cells: [String], _ weight: Font.Weight) -> some View {
		GridRow {
			ForEach(Array(cells.enumerated()), id: \.offset) { i, cell in
				Text(rich(cell)).font(.system(size: size, weight: weight == .regular && i == 0 ? .medium : weight)).lineSpacing(3)
					.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .topLeading)
			}
		}
	}
}
