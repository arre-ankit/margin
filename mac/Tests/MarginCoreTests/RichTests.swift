import XCTest

@testable import MarginCore

final class RichTests: XCTestCase {
	func testATableCopiedFromAChatKeepsItsShape() {
		let html = """
			<meta charset='utf-8'><table style="width: 100%"><thead><tr><th scope="col">Idea</th><th>What it means</th></tr></thead>
			<tbody><tr><td><strong>Reliability</strong></td><td>One part can break | the rest <code>a|b</code> runs</td></tr>
			<tr><td>Scale &amp; growth</td><td>Line one<br>line two</td></tr></tbody></table>
			"""
		XCTAssertEqual(
			Rich.markdown(html: html),
			#"""
			| Idea | What it means |
			| --- | --- |
			| **Reliability** | One part can break \| the rest `a\|b` runs |
			| Scale & growth | Line one line two |
			"""#)
	}

	func testHeadingsListsCodeAndLinks() {
		let html = """
			<h2>Load</h2><p>Say <em>what</em> is <strong>growing </strong>first.</p><ul><li><p>Reads</p><ol><li>cache</li><li>replicas</li></ol></li><li>Writes</li></ul>
			<pre><code class="hljs language-python">def f(x):\n    return x &lt; 2</code></pre><p><a href="https://example.com/a_(b)">Source</a> <a href="javascript:alert(1)">bad</a></p><button>Copy</button>
			"""
		XCTAssertEqual(
			Rich.markdown(html: html),
			"""
			## Load

			Say *what* is **growing** first.

			- Reads
			  1. cache
			  2. replicas
			- Writes

			```python
			def f(x):
			    return x < 2
			```

			[Source](https://example.com/a_%28b%29) bad
			""")
	}

	func testPlainWordsStayPlain() {
		XCTAssertNil(Rich.markdown(html: "<meta charset='utf-8'><span style=\"color: red\">Just a sentence.</span>"))
		XCTAssertNil(Rich.markdown(html: "<b style=\"font-weight:normal;\"><p>From Google Docs</p></b>"))
		XCTAssertEqual(Rich.markdown(html: "<p>1. not a list, 2 * 3 <b>yes</b></p>"), #"\1. not a list, 2 \* 3 **yes**"#)
	}

	func testTabsBecomeATableButIndentedCodeDoesNot() {
		XCTAssertEqual(Rich.table(tabs: "Idea\tMeaning\nReliable\tKeeps going"), "| Idea | Meaning |\n| --- | --- |\n| Reliable | Keeps going |")
		XCTAssertNil(Rich.table(tabs: "\tif x\n\treturn"))
		XCTAssertNil(Rich.table(tabs: "one\ttwo\nthree"))
		XCTAssertNil(Rich.table(tabs: "one\ttwo"))
	}

	func testReadingItBack() {
		let blocks = Rich.read(
			#"""
			# Title

			| a | b |
			| --- | --- |
			| 1 \| 2 | |

			- one
			  - deeper
			2. two

			```sql
			select 1

			```
			> said **so**

			![Ring](https://example.com/r.png)

			last
			line
			"""#)
		XCTAssertEqual(
			blocks,
			[
				.heading(1, "Title"), .table(["a", "b"], [["1 | 2", ""]]),
				.list([.init(mark: "•", depth: 0, text: "one"), .init(mark: "•", depth: 1, text: "deeper"), .init(mark: "2.", depth: 0, text: "two")]),
				.code("sql", "select 1\n"), .quote([.paragraph("said **so**")]), .picture("Ring", URL(string: "https://example.com/r.png")!),
				.paragraph("last\nline"),
			])
	}

	func testBrokenHTMLNeverHangsOrCrashes() {
		_ = Rich.markdown(html: String(repeating: "<div><b>", count: 5000) + "x")
		_ = Rich.markdown(html: "<table><tr><td>a<td>b<tr><td>c</table></p></p><li")
		XCTAssertEqual(Rich.markdown(html: "<table><tr><td>a<td>b<tr><td>c<td>d</table>"), "| a | b |\n| --- | --- |\n| c | d |")
	}
}
