/** One chapter per line. Copes with a contents page pasted straight from a shop or a PDF. */
export const chapterLines = (text: string): string[] =>
	text
		.split("\n")
		.map((line) =>
			line
				.replace(/^\s*(?:chapter\s+)?\d{1,2}\s*[.:)\-–]\s*/i, "")
				.replace(/^\s*[-•*]\s+/, "")
				.replace(/(?:\s*\.{2,}\s*|\s{2,}|\t)\d{1,4}\s*$/, "")
				.trim(),
		)
		.filter(Boolean)
		.slice(0, 100);
