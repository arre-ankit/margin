import type { Entry } from "./api.ts";

export type Span = { chapter: Entry; share: number };

/**
 * A book's chapters in order, and how much of its page edge each one takes. With the page each chapter
 * starts on, longer chapters are thicker. Without, they're equal. The Mac and iPhone apps have the same
 * rules in PageEdge.
 */
export function edgeOf(chapters: Array<Entry>): Array<Span> {
	const all = [...chapters].sort((a, b) => a.position - b.position);
	const starts = all.map((c) => c.meta.startPage ?? 0);
	const byPage = starts.every((s, i) => s > (starts[i - 1] ?? 0));
	// Nobody says where the last chapter ends, so it's as long as the others usually are.
	const last = starts.at(-1) ?? 0;
	const ends = [...starts.slice(1), last + Math.max(10, Math.round(last / all.length))];
	const pages = ends.at(-1)! - (starts[0] ?? 0);
	return all.map((chapter, i) => ({
		chapter,
		share: byPage ? (ends[i] - starts[i]) / pages : 1 / all.length,
	}));
}

/** The narrowest a chapter can be and still show its name. */
export const ROOM = 80;

/** As few rows as leave every chapter room for its name, all about as full. */
export function rowsOf<T>(all: Array<T>, width: number): Array<Array<T>> {
	const fit = Math.max(1, Math.floor((width + 3) / (ROOM + 3)));
	const each = Math.ceil(all.length / Math.ceil(all.length / fit));
	return Array.from({ length: Math.ceil(all.length / each) }, (_, i) =>
		all.slice(i * each, (i + 1) * each),
	);
}
