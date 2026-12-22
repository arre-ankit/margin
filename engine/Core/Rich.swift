import Foundation

/// Keeps the shape of what was copied. Apps put a formatted copy (HTML) on the clipboard next to the plain
/// text; this turns it into Markdown, which both Margin apps can draw, search and edit.
public enum Rich {
	/// Nil when there's nothing but plain words, so ordinary text stays exactly as it was.
	public static func markdown(html: String) -> String? {
		let root = parse(html)
		guard root.contains({ shaped.contains($0.tag) && !($0.tag == "b" && $0.isLight) }) else { return nil }
		let text = blocks(root, depth: 0).joined(separator: "\n\n")
			.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
			.trimmingCharacters(in: .whitespacesAndNewlines)
		return text.isEmpty ? nil : text
	}

	/// Spreadsheets, and tables copied without formatting, separate their columns with tabs.
	public static func table(tabs text: String) -> String? {
		let rows = text.split(whereSeparator: \.isNewline).map {
			$0.split(separator: "\t", omittingEmptySubsequences: false).map { escape($0.trimmingCharacters(in: .whitespaces), cell: true) }
		}
		guard rows.count >= 2, let width = rows.first?.count, width >= 2, width <= 20, rows.allSatisfy({ $0.count == width }),
			// Indented code has tabs too, but its first column is empty.
			rows.filter({ !$0[0].isEmpty }).count * 2 > rows.count
		else { return nil }
		return grid(rows)
	}

	private static let shaped: Set<String> = [
		"table", "ul", "ol", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "code", "strong", "b", "em", "i", "blockquote",
	]
	private static let ignored: Set<String> = ["script", "style", "head", "title", "button", "svg", "noscript", "template", "select"]
	private static let void: Set<String> = ["br", "hr", "img", "input", "meta", "link", "col", "wbr", "source"]
	private static let block: Set<String> = [
		"p", "div", "section", "article", "header", "footer", "main", "aside", "figure", "figcaption", "body", "html", "table", "ul",
		"ol", "li", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "blockquote", "hr", "dl", "dt", "dd", "details", "summary",
	]

	final class Node {
		let tag: String
		let attributes: [String: String]
		var text = ""
		var children: [Node] = []
		weak var parent: Node?
		var level = 0
		init(_ tag: String, _ attributes: [String: String] = [:]) {
			self.tag = tag
			self.attributes = attributes
		}
		/// Google Docs wraps everything in a bold tag that isn't bold.
		var isLight: Bool { attributes["style"]?.range(of: #"font-weight:\s*(normal|400)"#, options: .regularExpression) != nil }
		func contains(_ test: (Node) -> Bool) -> Bool { test(self) || children.contains { $0.contains(test) } }
		func all(_ wanted: Set<String>, stopAt: Set<String> = []) -> [Node] {
			children.flatMap { wanted.contains($0.tag) ? [$0] : stopAt.contains($0.tag) ? [] : $0.all(wanted, stopAt: stopAt) }
		}
	}

	// MARK: Reading HTML

	private static let token = try! NSRegularExpression(
		pattern: #"<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<!?/?([a-zA-Z][\w:-]*)((?:"[^"]*"|'[^']*'|[^'">])*)>"#)
	private static let attribute = try! NSRegularExpression(pattern: #"([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#)

	static func parse(_ html: String) -> Node {
		let root = Node("root")
		var here = root
		let all = html as NSString
		var last = 0
		func write(_ range: NSRange) {
			guard range.length > 0 else { return }
			let node = Node("#text")
			node.text = decode(all.substring(with: range))
			node.parent = here
			here.children.append(node)
		}
		for m in token.matches(in: html, range: NSRange(location: 0, length: all.length)) {
			write(NSRange(location: last, length: m.range.location - last))
			last = m.range.location + m.range.length
			guard m.range(at: 1).location != NSNotFound else { continue }
			let raw = all.substring(with: m.range)
			let tag = all.substring(with: m.range(at: 1)).lowercased()
			if raw.hasPrefix("<!") { continue }
			if raw.hasPrefix("</") {
				var up: Node? = here
				while let node = up, node.tag != tag { up = node.parent }
				if let node = up, let parent = node.parent { here = parent }
				continue
			}
			// These may be left open, and end where the next one starts.
			if ["li", "td", "th", "tr", "p"].contains(tag) {
				let ends: Set<String> = tag == "tr" ? ["td", "th", "tr"] : tag == "td" || tag == "th" ? ["td", "th"] : [tag]
				while ends.contains(here.tag), let parent = here.parent { here = parent }
			}
			var found: [String: String] = [:]
			let inside = all.substring(with: m.range(at: 2))
			for a in attribute.matches(in: inside, range: NSRange(inside.startIndex..., in: inside)) {
				let value = (2...4).lazy.compactMap { Range(a.range(at: $0), in: inside) }.first.map { String(inside[$0]) } ?? ""
				found[String(inside[Range(a.range(at: 1), in: inside)!]).lowercased()] = decode(value)
			}
			let node = Node(tag, found)
			node.parent = here
			here.children.append(node)
			node.level = here.level + 1
			// No real page nests this deep. Beyond it, tags are treated as side by side so nothing overflows.
			if !void.contains(tag) && !inside.hasSuffix("/") && node.level < 200 { here = node }
		}
		write(NSRange(location: last, length: all.length - last))
		return root
	}

	private static let names = [
		"amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—", "hellip": "…",
		"lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·", "times": "×", "rarr": "→", "larr": "←",
		"le": "≤", "ge": "≥", "ne": "≠", "deg": "°", "copy": "©",
	]
	private static let entity = try! NSRegularExpression(pattern: #"&(#[xX]?[0-9a-fA-F]+|[a-zA-Z]+);"#)
	static func decode(_ text: String) -> String {
		guard text.contains("&") else { return text }
		var out = ""
		var last = text.startIndex
		for m in entity.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
			let whole = Range(m.range, in: text)!
			let name = String(text[Range(m.range(at: 1), in: text)!])
			out += text[last..<whole.lowerBound]
			if name.hasPrefix("#") {
				let hex = name.dropFirst().first.map { "xX".contains($0) } ?? false
				let code = hex ? UInt32(name.dropFirst(2), radix: 16) : UInt32(name.dropFirst())
				out += code.flatMap(Unicode.Scalar.init).map(String.init) ?? String(text[whole])
			} else {
				out += names[name] ?? String(text[whole])
			}
			last = whole.upperBound
		}
		return out + text[last...]
	}

	// MARK: Writing Markdown

	private static func escape(_ text: String, cell: Bool = false) -> String {
		var out = text.replacingOccurrences(of: #"([\\`*\[\]<])"#, with: #"\\$1"#, options: .regularExpression)
			.replacingOccurrences(of: #"(?<![\p{L}\p{N}])_|_(?![\p{L}\p{N}])"#, with: #"\\_"#, options: .regularExpression)
		if cell { out = out.replacingOccurrences(of: "|", with: #"\|"#) }
		return out
	}
	private static func plain(_ node: Node) -> String {
		node.tag == "#text" ? node.text : node.tag == "br" ? "\n" : ignored.contains(node.tag) ? "" : node.children.map(plain).joined()
	}
	private static func hidden(_ node: Node) -> Bool {
		ignored.contains(node.tag) || node.attributes["aria-hidden"] == "true"
	}

	private static func inline(_ nodes: [Node], cell: Bool) -> String {
		nodes.map { node -> String in
			if hidden(node) { return "" }
			switch node.tag {
			case "#text":
				return escape(node.text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression), cell: cell)
			case "br": return cell ? " " : "\n"
			case "strong", "b": return node.isLight ? inline(node.children, cell: cell) : wrap(inline(node.children, cell: cell), "**")
			case "em", "i": return wrap(inline(node.children, cell: cell), "*")
			case "del", "s": return wrap(inline(node.children, cell: cell), "~~")
			case "code", "kbd", "samp":
				let text = plain(node).trimmingCharacters(in: .whitespacesAndNewlines)
				let safe = cell ? text.replacingOccurrences(of: "|", with: #"\|"#) : text
				return text.isEmpty ? "" : text.contains("`") ? "`` \(safe) ``" : "`\(safe)`"
			case "a":
				let text = inline(node.children, cell: cell)
				guard let link = node.attributes["href"], isWeb(link), !text.trimmingCharacters(in: .whitespaces).isEmpty else { return text }
				return "[\(text.trimmingCharacters(in: .whitespaces))](\(address(link)))"
			case "img":
				guard let link = node.attributes["src"], isWeb(link) else { return "" }
				return "![\(escape(node.attributes["alt"] ?? "", cell: cell))](\(address(link)))"
			case "input":
				return node.attributes["type"] == "checkbox" ? (node.attributes["checked"] == nil ? "☐ " : "☑ ") : ""
			default:
				let text = inline(node.children, cell: cell)
				return block.contains(node.tag) ? " \(text) " : text
			}
		}.joined()
	}
	private static func isWeb(_ link: String) -> Bool { link.range(of: #"^https?://\S+$"#, options: .regularExpression) != nil }
	private static func address(_ link: String) -> String {
		link.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
	}
	/// "** bold **" isn't bold in Markdown: the marks have to touch the words.
	private static func wrap(_ text: String, _ mark: String) -> String {
		let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !words.isEmpty else { return text }
		return (text.first!.isWhitespace ? " " : "") + mark + words + mark + (text.last!.isWhitespace ? " " : "")
	}
	private static func tidy(_ text: String) -> String {
		text.replacingOccurrences(of: #"[ \t]*\n[ \t]*"#, with: "\n", options: .regularExpression)
			.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private static func blocks(_ node: Node, depth: Int) -> [String] {
		// Damaged HTML can nest endlessly. Past this, just take the words.
		guard depth < 60 else { return [tidy(plain(node))] }
		var out: [String] = []
		var run: [Node] = []
		func endRun() {
			let text = tidy(inline(run, cell: false))
			// A line that happens to start like a list or heading should stay a sentence.
			if !text.isEmpty { out.append(text.replacingOccurrences(of: #"(?m)^(#{1,6} |[-+>] |\d+[.)] )"#, with: #"\\$1"#, options: .regularExpression)) }
			run = []
		}
		for child in node.children {
			if hidden(child) { continue }
			guard block.contains(child.tag) || child.contains({ block.contains($0.tag) }) else {
				run.append(child)
				continue
			}
			endRun()
			switch child.tag {
			case "h1", "h2", "h3", "h4", "h5", "h6":
				let text = tidy(inline(child.children, cell: true)).replacingOccurrences(of: "\n", with: " ")
				if !text.isEmpty { out.append(String(repeating: "#", count: Int(child.tag.dropFirst())!) + " " + text) }
			case "table": if let table = table(child) { out.append(table) }
			case "ul", "ol": out.append(list(child, depth: depth))
			case "pre":
				let text = plain(child).trimmingCharacters(in: .newlines)
				let code = child.all(["code"]).first
				let name = [code, child].compactMap { $0?.attributes["class"] }.joined(separator: " ")
				let language = name.range(of: #"(?<=language-)[\w+#-]+"#, options: .regularExpression).map { String(name[$0]) } ?? ""
				let fence = text.contains("```") ? "````" : "```"
				if !text.isEmpty { out.append("\(fence)\(language)\n\(text)\n\(fence)") }
			case "blockquote":
				let inner = blocks(child, depth: depth + 1).joined(separator: "\n\n")
				out.append(inner.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n"))
			case "hr": out.append("---")
			default: out += blocks(child, depth: depth + 1)
			}
		}
		endRun()
		return out
	}
	private static func list(_ node: Node, depth: Int) -> String {
		let first = Int(node.attributes["start"] ?? "") ?? 1
		return node.children.filter { $0.tag != "#text" }.enumerated().map { i, item in
			let mark = node.tag == "ol" ? "\(first + i). " : "- "
			let inner = item.tag == "li" ? blocks(item, depth: depth + 1) : [list(item, depth: depth + 1)]
			let pad = String(repeating: " ", count: mark.count)
			// A list inside a list sits right under its line; other things need a gap.
			let text = inner.enumerated().map { n, b in
				n == 0 ? b : (b.range(of: #"^(- |\d+\. )"#, options: .regularExpression) != nil ? "\n" : "\n\n") + b
			}.joined()
			return mark + text.replacingOccurrences(of: "\n", with: "\n" + pad)
		}.joined(separator: "\n").replacingOccurrences(of: #"(?m)^ +$"#, with: "", options: .regularExpression)
	}
	private static func table(_ node: Node) -> String? {
		let rows = node.all(["tr"], stopAt: ["table"]).map { row in
			row.children.filter { $0.tag == "td" || $0.tag == "th" }.flatMap { cell -> [String] in
				let text = tidy(inline(cell.children, cell: true)).replacingOccurrences(of: "\n", with: " ")
				// A cell across several columns keeps the ones after it in place.
				return [text] + Array(repeating: "", count: min(20, max(0, (Int(cell.attributes["colspan"] ?? "") ?? 1) - 1)))
			}
		}.filter { !$0.isEmpty }
		// Some pages use a one-column table just to place things.
		guard let width = rows.map(\.count).max() else { return nil }
		return width == 1 ? rows.map { $0[0] }.joined(separator: "\n\n") : grid(rows)
	}
	private static func grid(_ rows: [[String]]) -> String {
		let width = rows.map(\.count).max() ?? 0
		let lines = rows.map { row in "| " + (row + Array(repeating: "", count: width - row.count)).joined(separator: " | ") + " |" }
		return ([lines[0], "|" + String(repeating: " --- |", count: width)] + lines.dropFirst()).joined(separator: "\n")
	}

	// MARK: Drawing Markdown

	public indirect enum Block: Equatable, Sendable {
		case heading(Int, String)
		case paragraph(String)
		case list([Item])
		case table([String], [[String]])
		case code(String, String)
		case quote([Block])
		case picture(String, URL)
		case rule
	}
	public struct Item: Equatable, Sendable {
		public var mark: String
		public var depth: Int
		public var text: String
	}

	/// Splits Markdown into the pieces the Mac app draws. Words inside each piece keep their bold, code and links.
	public static func read(_ markdown: String) -> [Block] {
		var out: [Block] = []
		let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
		var words: [String] = []
		var i = 0
		func starts(_ line: String, _ pattern: String) -> [String]? {
			guard let regex = try? NSRegularExpression(pattern: pattern),
				let m = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
			else { return nil }
			return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: line).map { String(line[$0]) } ?? "" }
		}
		func endWords() {
			let text = words.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
			words = []
			guard !text.isEmpty else { return }
			if let m = starts(text, #"^!\[((?:\\.|[^\]])*)\]\((https?://[^)\s]+)\)$"#), let url = URL(string: m[2]) {
				out.append(.picture(m[1], url))
			} else {
				out.append(.paragraph(text))
			}
		}
		let bullet = #"^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$"#
		while i < lines.count {
			let line = lines[i]
			if let m = starts(line, #"^\s*(`{3,}|~{3,})\s*([\w+#-]*)"#) {
				endWords()
				var code: [String] = []
				i += 1
				while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(m[1]) {
					code.append(lines[i])
					i += 1
				}
				out.append(.code(m[2], code.joined(separator: "\n")))
			} else if let m = starts(line, #"^(#{1,6})\s+(.*?)\s*#*$"#) {
				endWords()
				out.append(.heading(m[1].count, m[2]))
			} else if starts(line, #"^\s*([-*_])(\s*\1){2,}\s*$"#) != nil {
				endWords()
				out.append(.rule)
			} else if line.contains("|"), i + 1 < lines.count, starts(lines[i + 1], #"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)+\|?\s*$"#) != nil {
				endWords()
				let head = cells(line)
				var rows: [[String]] = []
				i += 2
				while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
					let row = cells(lines[i])
					rows.append(Array((row + Array(repeating: "", count: max(0, head.count - row.count))).prefix(head.count)))
					i += 1
				}
				out.append(.table(head, rows))
				continue
			} else if starts(line, #"^\s*>"#) != nil {
				endWords()
				var inner: [String] = []
				while i < lines.count, let m = starts(lines[i], #"^\s*>\s?(.*)$"#) {
					inner.append(m[1])
					i += 1
				}
				out.append(.quote(read(inner.joined(separator: "\n"))))
				continue
			} else if starts(line, bullet) != nil {
				endWords()
				var items: [Item] = []
				while i < lines.count {
					if let m = starts(lines[i], bullet) {
						let mark = "-*+".contains(m[2]) ? "•" : m[2]
						items.append(Item(mark: mark, depth: min(6, m[1].replacingOccurrences(of: "\t", with: "  ").count / 2), text: m[3]))
					} else if !lines[i].trimmingCharacters(in: .whitespaces).isEmpty, lines[i].first?.isWhitespace == true {
						items[items.count - 1].text += "\n" + lines[i].trimmingCharacters(in: .whitespaces)
					} else {
						break
					}
					i += 1
				}
				out.append(.list(items))
				continue
			} else if line.trimmingCharacters(in: .whitespaces).isEmpty {
				endWords()
			} else {
				words.append(line)
			}
			i += 1
		}
		endWords()
		return out
	}
	private static func cells(_ line: String) -> [String] {
		var text = line.trimmingCharacters(in: .whitespaces)
		if text.hasPrefix("|") { text.removeFirst() }
		if text.hasSuffix("|") && !text.hasSuffix(#"\|"#) { text.removeLast() }
		return text.replacingOccurrences(of: #"\|"#, with: "\u{1}").components(separatedBy: "|")
			.map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
	}
}
