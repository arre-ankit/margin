/**
 * Looks books up in two free catalogues that need no key. Open Library has the search, authors and
 * covers. Chapters come from the Library of Congress when it has them, since its lists are typed in
 * by librarians, and from Open Library otherwise.
 */
const AGENT = { "user-agent": "study-notes/1.0" };
const DAY = 86_400;

export type Book = {
	key: string;
	title: string;
	author: string;
	year: number | null;
	cover: number | null;
};
export type Chapters = { chapters: string[]; source: string | null };

/** The body, or null if the catalogue is down, slow or stops partway. */
async function get(url: string, seconds: number): Promise<string | null> {
	try {
		const res = await fetch(url, {
			headers: AGENT,
			signal: AbortSignal.timeout(seconds * 1000),
			cf: { cacheEverything: true, cacheTtlByStatus: { "200-299": DAY, "300-599": 0 } },
		});
		return res.ok ? await res.text() : null;
	} catch {
		return null;
	}
}
function parse<T>(body: string | null): T | null {
	try {
		return body ? (JSON.parse(body) as T) : null;
	} catch {
		return null;
	}
}

const plain = (text: string) =>
	text
		.normalize("NFKD")
		.replaceAll(/\p{M}/gu, "")
		.toLowerCase()
		.replaceAll(/[^\p{L}\p{N}]+/gu, " ")
		.trim();
const mainTitle = (title: string) => title.split(/[:(]/)[0].trim();
const text = (value: unknown) => (typeof value === "string" ? value : "");

export async function findBooks(query: string): Promise<Book[] | null> {
	const words = plain(query).split(" ").filter(Boolean);
	if (!words.length) {
		return [];
	}
	const params = new URLSearchParams({
		// The last word may still be being typed, or may be finished. The catalogue only matches whole
		// words properly without the star, and only half-typed ones with it, so ask for either.
		q: `(${words.join(" ")}) OR (${words.join(" ")}*)`,
		limit: "40",
		fields: "key,title,author_name,cover_i,first_publish_year",
	});
	const data = parse<{
		docs?: Array<{
			key?: unknown;
			title?: unknown;
			author_name?: unknown;
			cover_i?: unknown;
			first_publish_year?: unknown;
		}>;
	}>(await get(`https://openlibrary.org/search.json?${params}`, 12));
	if (!data?.docs) {
		return null;
	}
	const books = data.docs.flatMap((d) => {
		const key = /^\/works\/(OL\d+W)$/.exec(text(d.key))?.[1];
		const authors = Array.isArray(d.author_name) ? d.author_name.map(text) : [];
		return key && text(d.title)
			? {
					key,
					title: text(d.title).slice(0, 300),
					author: authors.slice(0, 3).join(", ").slice(0, 200),
					year: typeof d.first_publish_year === "number" ? d.first_publish_year : null,
					cover: typeof d.cover_i === "number" && d.cover_i > 0 ? d.cover_i : null,
				}
			: [];
	});
	return rank(books, words).slice(0, 8);
}

/** The catalogue returns loose matches too. Keep books that have every typed word, titles that start with it first. */
export function rank(books: Book[], words: string[]): Book[] {
	const typed = words.join(" ");
	const seen = new Set<string>();
	const fits = books.filter((b) => {
		const all = plain(`${b.title} ${b.author}`).split(" ");
		const same = `${plain(mainTitle(b.title))}/${plain(b.author.split(",")[0])}`;
		return (
			words.every((w) => all.some((a) => a.startsWith(w))) && !seen.has(same) && seen.add(same)
		);
	});
	const starts = (b: Book) => plain(b.title).startsWith(typed);
	return [...fits.filter(starts), ...fits.filter((b) => !starts(b))];
}

const EXTRA =
	/^(?:(?:table of )?contents|index|preface.*|foreword.*|afterword.*|acknowledge?ments?|about the (?:authors?|cover|technology)|on the cover|copyright.*|dedication|colophon|bibliography|references|glossary|list of (?:figures|tables).*|title page|cover|part \w+ conclusion|(?:part|section) [\divxl]+)$/i;

function tidy(titles: string[]): string[] {
	const seen = new Set<string>();
	const list = titles
		.map((t) =>
			t
				.replaceAll(/\s+/g, " ")
				.replace(/[\s.]+$/, "")
				.trim()
				.slice(0, 300),
		)
		.filter((t) => t && !EXTRA.test(t) && !/^[\divxl.]+$/i.test(t))
		// Some lists repeat a chapter, but two parts can each have an "Introduction and overview".
		.filter(
			(t, i, all) =>
				t !== all[i - 1] &&
				(seen.has(t) ? /^(?:introduction|overview|summary)/i.test(t) : seen.add(t)),
		);
	return list.length >= 3 && list.length <= 80 ? list : [];
}

/** A librarian's list: "Part 1. Foundations. Reliable systems -- Data models -- Part 2. …" */
export function fromCatalogue(note: string): string[] {
	const pieces = note
		.replace(/^\s*(?:machine[- ]generated )?contents(?: note)?s?\s*:/i, "")
		.split(/\s*--\s*/)
		.flatMap((group) => group.split(/\s+;\s+/))
		.map((piece) => piece.replace(/^\s*(?:part|section|pt\.?|unit)\s+[\divxl]+\s*[.:]\s*/i, ""))
		.map((piece) => piece.replace(/^\s*(?:chapter\s+)?\d{1,2}[.:)]\s+/i, ""))
		// The name of a part runs into its first chapter: "Derived data. Batch processing".
		.map(
			(piece) => /^[^.]{3,60}(?<!\b(?:vs|dr|mr|st|no|vol))\.\s+(\S.*)$/i.exec(piece)?.[1] ?? piece,
		);
	return tidy(pieces);
}

type Line = { level?: unknown; label?: unknown; title?: unknown };
export function fromOpenLibrary(lines: Line[]): string[] {
	const rows = lines.map((l) => {
		const [label, title] = [text(l.label).trim(), text(l.title).trim()];
		// Some entries have the page number where the title should be.
		return /^[\divxl]*$/i.test(title) && label.length > 3
			? { level: Number(l.level) || 0, label: "", title: label }
			: { level: Number(l.level) || 0, label, title };
	});
	const named = rows.filter((r) => /^(?:chapter\s*)?\d{1,2}[.:]?$/i.test(r.label));
	const spelled = rows.filter((r) => /^chapter\s+\w+/i.test(r.title));
	const top = Math.min(...rows.map((r) => r.level));
	const chosen =
		[named, spelled, rows.filter((r) => r.level === top)].find((g) => g.length >= 3) ?? [];
	return tidy(chosen.map((r) => r.title.replace(/^(?:chapter\s+)?\d{1,2}\s*[.:)-]\s*/i, "")));
}

const decode = (xml: string) =>
	xml
		.replaceAll(/&#x([\da-f]+);/gi, (_, n: string) => String.fromCodePoint(Number.parseInt(n, 16)))
		.replaceAll(/&#(\d+);/g, (_, n: string) => String.fromCodePoint(Number(n)))
		.replaceAll("&lt;", "<")
		.replaceAll("&gt;", ">")
		.replaceAll("&quot;", '"')
		.replaceAll("&apos;", "'")
		.replaceAll("&amp;", "&");

/** Picks the newest edition of this very book that lists its chapters. */
export function pickRecord(xml: string, title: string): string[] {
	const wanted = plain(mainTitle(title));
	const records = xml.split(/<(?:\w+:)?recordData>/).slice(1);
	const field = (record: string, tag: string) =>
		[...record.matchAll(new RegExp(`tag="${tag}"[\\s\\S]*?</(?:\\w+:)?datafield>`, "g"))].map((m) =>
			[...m[0].matchAll(/code="([a-z])">([^<]*)/g)].map((s) => ({
				code: s[1],
				text: decode(s[2]),
			})),
		);
	return (
		records
			.map((record) => ({
				name: plain(
					(field(record, "245")[0] ?? [])
						.filter((s) => s.code === "a" || s.code === "b")
						.map((s) => s.text)
						.join(" "),
				),
				year: Number(/tag="008">.{7}(\d{4})/.exec(record)?.[1]) || 0,
				chapters: fromCatalogue(
					field(record, "505")
						.flatMap((f) => f.map((s) => s.text))
						.join(" "),
				),
			}))
			.filter((r) => r.chapters.length && (r.name === wanted || r.name.startsWith(`${wanted} `)))
			.sort((a, b) => b.year - a.year)[0]?.chapters ?? []
	);
}

async function libraryOfCongress(title: string, author: string): Promise<string[]> {
	const clean = (s: string) => s.replaceAll(/["\\]/g, " ").trim();
	const surname = clean(author.split(",")[0]).split(/\s+/).at(-1);
	const query = `dc.title="${clean(mainTitle(title))}"${surname ? ` and dc.creator="${surname}"` : ""}`;
	const params = new URLSearchParams({
		version: "1.1",
		operation: "searchRetrieve",
		maximumRecords: "10",
		recordSchema: "marcxml",
		query,
	});
	const xml = await get(`http://lx2.loc.gov:210/LCDB?${params}`, 14);
	return xml ? pickRecord(xml, title) : [];
}

async function openLibrary(key: string): Promise<string[]> {
	const data = parse<{
		entries?: Array<{ table_of_contents?: Line[]; languages?: Array<{ key?: string }> }>;
	}>(await get(`https://openlibrary.org/works/${key}/editions.json?limit=100`, 14));
	const lists = (data?.entries ?? [])
		.filter((e) => Array.isArray(e.table_of_contents))
		.filter((e) => !e.languages?.length || e.languages.some((l) => l.key === "/languages/eng"))
		.map((e) => fromOpenLibrary(e.table_of_contents!));
	return lists.sort((a, b) => b.length - a.length)[0] ?? [];
}

export async function findChapters(key: string, title: string, author: string): Promise<Chapters> {
	const [congress, open] = await Promise.all([libraryOfCongress(title, author), openLibrary(key)]);
	if (congress.length) {
		return { chapters: congress, source: "Library of Congress" };
	}
	return { chapters: open, source: open.length ? "Open Library" : null };
}
