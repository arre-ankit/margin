/** Which notes can become one. The Mac and iPhone apps have the same rule in Merge.swift. */
type Note = { id: string; meta: { type?: string; result?: string } };

const WORDS = new Set(["text", "quote", "code"]);
/** A picture, a drawing, a link or an artifact. One note has room for one of these. */
export const isThing = (e: Note): boolean => !WORDS.has(e.meta.type ?? "text");

/** Handwriting belongs to its place in a PDF, and every try at a problem counts by itself. */
const alone = (e: Note) => e.meta.type === "ink" || Boolean(e.meta.result);
export const canMerge = (a: Note, b: Note): boolean =>
	a.id !== b.id && !alone(a) && !alone(b) && !(isThing(a) && isThing(b));
