/** Markdown without the page it came from, so the server can use it too. */
export function escape(text: string, cell: boolean): string {
	const out = text
		.replaceAll(/[\\`*[\]<]/g, String.raw`\$&`)
		.replaceAll(/(?<![\p{L}\p{N}])_|_(?![\p{L}\p{N}])/gu, String.raw`\_`);
	return cell ? out.replaceAll("|", String.raw`\|`) : out;
}
export function grid(rows: string[][]): string {
	const width = Math.max(...rows.map((r) => r.length));
	const lines = rows.map(
		(r) => `| ${[...r, ...Array.from({ length: width - r.length }, () => "")].join(" | ")} |`,
	);
	return [lines[0], `|${" --- |".repeat(width)}`, ...lines.slice(1)].join("\n");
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

/** Plain words as Markdown that reads exactly the same: nothing in them turns into a list or a heading. */
export const literal = (text: string): string =>
	escape(text, false)
		.replaceAll(/^(#{1,6} |[-+>] )/gm, String.raw`\$1`)
		.replaceAll(/^(\d+)([.)] )/gm, String.raw`$1\$2`);
