/** Keeps the shape of what was copied. The Mac app does the same in Rich.swift, so both agree. */
const SHAPED = "table,ul,ol,h1,h2,h3,h4,h5,h6,pre,code,strong,b,em,i,blockquote";
const BLOCK =
	"p,div,section,article,header,footer,main,aside,figure,figcaption,table,ul,ol,li,h1,h2,h3,h4,h5,h6,pre,blockquote,hr,dl,dt,dd,details,summary";
const IGNORED = "script,style,head,title,button,svg,noscript,template,select,[aria-hidden=true]";

const isLight = (e: Element) => /font-weight:\s*(?:normal|400)/.test(e.getAttribute("style") ?? "");
const isWeb = (link: string | null): link is string => /^https?:\/\/\S+$/.test(link ?? "");
const address = (link: string) => link.replaceAll("(", "%28").replaceAll(")", "%29");

function escape(text: string, cell: boolean): string {
	const out = text
		.replaceAll(/[\\`*[\]<]/g, String.raw`\$&`)
		.replaceAll(/(?<![\p{L}\p{N}])_|_(?![\p{L}\p{N}])/gu, String.raw`\_`);
	return cell ? out.replaceAll("|", String.raw`\|`) : out;
}
/** "** bold **" isn't bold in Markdown: the marks have to touch the words. */
function wrap(text: string, mark: string): string {
	const words = text.trim();
	return words
		? `${/^\s/.test(text) ? " " : ""}${mark}${words}${mark}${/\s$/.test(text) ? " " : ""}`
		: text;
}
const tidy = (text: string) =>
	text
		.replaceAll(/[ \t]*\n[ \t]*/g, "\n")
		.replaceAll(/[ \t]{2,}/g, " ")
		.trim();

function inline(nodes: Iterable<Node>, cell: boolean): string {
	return [...nodes]
		.map((node) => {
			if (node.nodeType === Node.TEXT_NODE) {
				return escape((node.textContent ?? "").replaceAll(/\s+/g, " "), cell);
			}
			if (!(node instanceof Element) || node.matches(IGNORED)) {
				return "";
			}
			const inner = () => inline(node.childNodes, cell);
			switch (node.localName) {
				case "br":
					return cell ? " " : "\n";
				case "strong":
				case "b":
					return isLight(node) ? inner() : wrap(inner(), "**");
				case "em":
				case "i":
					return wrap(inner(), "*");
				case "del":
				case "s":
					return wrap(inner(), "~~");
				case "code":
				case "kbd":
				case "samp": {
					const raw = (node.textContent ?? "").trim();
					const text = cell ? raw.replaceAll("|", String.raw`\|`) : raw;
					return raw ? (raw.includes("`") ? `\`\` ${text} \`\`` : `\`${text}\``) : "";
				}
				case "a": {
					const link = node.getAttribute("href");
					const text = inner();
					return isWeb(link) && text.trim() ? `[${text.trim()}](${address(link)})` : text;
				}
				case "img": {
					const link = node.getAttribute("src");
					return isWeb(link)
						? `![${escape(node.getAttribute("alt") ?? "", cell)}](${address(link)})`
						: "";
				}
				default:
					return node.matches(BLOCK) ? ` ${inner()} ` : inner();
			}
		})
		.join("");
}

function grid(rows: string[][]): string {
	const width = Math.max(...rows.map((r) => r.length));
	const lines = rows.map(
		(r) => `| ${[...r, ...Array.from({ length: width - r.length }, () => "")].join(" | ")} |`,
	);
	return [lines[0], `|${" --- |".repeat(width)}`, ...lines.slice(1)].join("\n");
}

function blocks(parent: Element, depth = 0): string[] {
	if (depth > 60) {
		return [tidy(parent.textContent ?? "")];
	}
	const out: string[] = [];
	let run: Node[] = [];
	const endRun = () => {
		const text = tidy(inline(run, false));
		if (text) {
			// A line that happens to start like a list or heading should stay a sentence.
			out.push(text.replaceAll(/^(#{1,6} |[-+>] |\d+[.)] )/gm, String.raw`\$1`));
		}
		run = [];
	};
	for (const child of parent.childNodes) {
		if (!(child instanceof Element) || !(child.matches(BLOCK) || child.querySelector(BLOCK))) {
			run.push(child);
			continue;
		}
		if (child.matches(IGNORED)) {
			continue;
		}
		endRun();
		const heading = /^h([1-6])$/.exec(child.localName);
		if (heading) {
			const text = tidy(inline(child.childNodes, true)).replaceAll("\n", " ");
			if (text) {
				out.push(`${"#".repeat(Number(heading[1]))} ${text}`);
			}
		} else if (child instanceof HTMLTableElement) {
			const rows = [...child.rows]
				.map((row) =>
					[...row.cells].flatMap((c) => [
						tidy(inline(c.childNodes, true)).replaceAll("\n", " "),
						...Array.from({ length: Math.min(20, c.colSpan - 1) }, () => ""),
					]),
				)
				.filter((row) => row.length);
			if (rows.length) {
				out.push(
					rows.every((r) => r.length === 1) ? rows.map((r) => r[0]).join("\n\n") : grid(rows),
				);
			}
		} else if (child.matches("ul,ol")) {
			out.push(list(child, depth));
		} else if (child.localName === "pre") {
			const code = child.querySelector("code");
			const text = (child.textContent ?? "").replaceAll(/^\n+|\n+$/g, "");
			const language =
				/language-([\w+#-]+)/.exec(`${code?.className ?? ""} ${child.className}`)?.[1] ?? "";
			const fence = text.includes("```") ? "````" : "```";
			if (text) {
				out.push(`${fence}${language}\n${text}\n${fence}`);
			}
		} else if (child.localName === "blockquote") {
			out.push(
				blocks(child, depth + 1)
					.join("\n\n")
					.replaceAll(/^/gm, "> "),
			);
		} else if (child.localName === "hr") {
			out.push("---");
		} else {
			out.push(...blocks(child, depth + 1));
		}
	}
	endRun();
	return out;
}

function list(node: Element, depth: number): string {
	const first = Number(node.getAttribute("start")) || 1;
	return [...node.children]
		.map((item, i) => {
			const mark = node.localName === "ol" ? `${first + i}. ` : "- ";
			const inner = item.localName === "li" ? blocks(item, depth + 1) : [list(item, depth + 1)];
			const text = inner
				.map((b, n) => (n ? (/^(?:- |\d+\. )/.test(b) ? "\n" : "\n\n") : "") + b)
				.join("");
			return mark + text.replaceAll("\n", `\n${" ".repeat(mark.length)}`);
		})
		.join("\n")
		.replaceAll(/^ +$/gm, "");
}

/** Null when there's nothing but plain words, so ordinary text stays exactly as it was. */
export function markdownFrom(html: string): string | null {
	const body = new DOMParser().parseFromString(html, "text/html").body;
	if (![...body.querySelectorAll(SHAPED)].some((e) => !(e.localName === "b" && isLight(e)))) {
		return null;
	}
	return (
		blocks(body)
			.join("\n\n")
			.replaceAll(/\n{3,}/g, "\n\n")
			.trim() || null
	);
}

/** Spreadsheets, and tables copied without formatting, separate their columns with tabs. */
export function tableFromTabs(text: string): string | null {
	const rows = text
		.split(/\r?\n/)
		.filter((l) => l.trim())
		.map((l) => l.split("\t").map((c) => escape(c.trim(), true)));
	const width = rows[0]?.length ?? 0;
	const even =
		rows.length >= 2 && width >= 2 && width <= 20 && rows.every((r) => r.length === width);
	// Indented code has tabs too, but its first column is empty.
	return even && rows.filter((r) => r[0]).length * 2 > rows.length ? grid(rows) : null;
}
