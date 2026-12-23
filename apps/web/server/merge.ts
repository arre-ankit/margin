import { literal, tableFromTabs } from "../client/markdown.ts";
import { isThing } from "../client/merge.ts";
import type { Bindings, EntryRow } from "./types.ts";

type Anchor = { page: number; rects?: Array<unknown> };
type Source = { app?: string; title?: string; url?: string };
type Meta = {
	type?: string;
	language?: string;
	key?: boolean;
	rich?: boolean;
	t?: number;
	stage?: string;
	anchor?: Anchor;
	also?: Array<Anchor>;
	source?: Source;
	/** Where the rest of a merged note came from. */
	sources?: Array<Source>;
	merged?: Before;
};
export type Part = { id: string; body: string; extra: string; created_at: number; meta: Meta };
/** What the note that stayed was like, kept with the one that went, so a merge can be undone. */
type Before = Pick<Part, "body" | "extra" | "created_at" | "meta"> & {
	into: string;
	at: number;
	links: Array<string>;
};

const join = (...texts: Array<string | undefined>) => texts.filter((t) => t?.trim()).join("\n\n");
const typeOf = (p: Part) => p.meta.type ?? "text";
const languageOf = (p: Part) => (p.meta.language === "Other" ? "" : (p.meta.language ?? ""));

function fenced(p: Part): string {
	const mark = p.body.includes("```") ? "````" : "```";
	return `${mark}${languageOf(p).toLowerCase()}\n${p.body}\n${mark}`;
}
const shapeOf = (p: Part) => (p.meta.rich ? p.extra : tableFromTabs(p.extra));
/** Everywhere the two came from, each named once. */
function sourcesOf(both: Array<Part>): Array<Source> {
	const all = both.flatMap((p) => [p.meta.source ?? [], p.meta.sources ?? []].flat());
	const seen = new Set<string | undefined>();
	return all.filter((s) => {
		const place = s.url ?? s.title ?? s.app;
		return place && !seen.has(place) && seen.add(place);
	});
}
/** A highlight as Markdown. A short key idea was standing in as a heading, so it becomes one. */
function marked(p: Part): string {
	return (
		shapeOf(p) ??
		(p.meta.key && !p.extra.trim().includes("\n") && p.extra.length < 120
			? `### ${literal(p.extra.trim())}`
			: literal(p.extra))
	);
}

/** Two notes as one, in the order they're given. It takes the first one's place on the page. */
export function combine(first: Part, second: Part): Part {
	const both = [first, second];
	const [a, b] = [first.meta, second.meta];
	const thing = both.find(isThing);
	const keep = thing ?? first;
	const anchors: Array<Anchor> = [];
	for (const next of both.flatMap((p) => [p.meta.anchor ?? [], p.meta.also ?? []].flat())) {
		const same = anchors.findIndex((x) => x.page === next.page);
		if (same < 0) {
			anchors.push(next);
		} else {
			const rects = [...(anchors[same].rects ?? []), ...(next.rects ?? [])];
			anchors[same] = { ...anchors[same], ...(rects.length && { rects }) };
		}
	}
	const [anchor, ...also] = anchors;
	const [source, ...sources] = sourcesOf(both);
	const meta: Meta = {
		...keep.meta,
		type: typeOf(keep),
		t: a.t ?? b.t,
		stage: a.stage ?? b.stage,
		source,
		sources: sources.length ? sources : undefined,
		anchor,
		also: also.length ? also : undefined,
		merged: undefined,
	};
	const done = (rest: Meta, body: string, extra: string): Part => ({
		id: keep.id,
		created_at: first.created_at,
		body,
		extra,
		meta: { ...meta, ...rest },
	});
	// What code and highlights look like among your own words.
	const written = (p: Part) =>
		typeOf(p) === "code"
			? fenced(p)
			: typeOf(p) === "quote"
				? join(marked(p).replaceAll(/^/gm, "> "), p.body)
				: p.body;
	if (thing) {
		return done({}, join(...both.map(written)), thing.extra);
	}
	const types = new Set(both.map(typeOf));
	if (types.has("quote")) {
		const kept = both.filter((p) => typeOf(p) !== "text");
		const rich =
			types.has("code") ||
			kept.some((p) => shapeOf(p) !== null) ||
			new Set(kept.map((p) => Boolean(p.meta.key))).size > 1;
		return done(
			{
				type: "quote",
				language: undefined,
				key: !rich && kept.every((p) => p.meta.key) ? true : undefined,
				rich: rich || undefined,
			},
			join(...both.map((p) => (typeOf(p) === "code" ? "" : p.body))),
			join(...kept.map((p) => (typeOf(p) === "code" ? fenced(p) : rich ? marked(p) : p.extra))),
		);
	}
	if (!types.has("text") && languageOf(first) === languageOf(second)) {
		return done({}, join(first.body, second.body), "");
	}
	return done({ type: "text", language: undefined }, join(...both.map(written)), "");
}

const part = (row: EntryRow): Part => ({ ...row, meta: JSON.parse(row.meta) as Meta });
const linksOf = (env: Bindings, id: string) =>
	env.DB.prepare(
		"SELECT CASE WHEN a = ?1 THEN b ELSE a END AS id FROM links WHERE a = ?1 OR b = ?1",
	)
		.bind(id)
		.all<{ id: string }>()
		.then((r) => r.results.map((l) => l.id));
const pair = (a: string, b: string) => (a < b ? [a, b] : [b, a]);

/** Null if the two together are more than one note can hold. The other note goes to the trash as it was. */
export async function merge(
	env: Bindings,
	first: EntryRow,
	second: EntryRow,
	max: number,
): Promise<{ id: string; gone: string } | null> {
	const [a, b] = [part(first), part(second)];
	const made = combine(a, b);
	const [stays, goes] = made.id === a.id ? [a, b] : [b, a];
	const [mine, theirs] = await Promise.all([linksOf(env, stays.id), linksOf(env, goes.id)]);
	const links = theirs.filter((id) => id !== stays.id && !mine.includes(id));
	const at = Date.now();
	const before: Before = {
		into: stays.id,
		at,
		links,
		body: stays.body,
		extra: stays.extra,
		created_at: stays.created_at,
		meta: stays.meta,
	};
	const meta = JSON.stringify(made.meta);
	const kept = JSON.stringify({ ...goes.meta, merged: before });
	if (
		meta.length + made.body.length + made.extra.length > max ||
		kept.length + goes.body.length + goes.extra.length > max
	) {
		return null;
	}
	await env.DB.batch([
		env.DB.prepare(
			"UPDATE entries SET body = ?, extra = ?, meta = ?, created_at = ?, updated_at = ? WHERE id = ?",
		).bind(made.body, made.extra, meta, made.created_at, at, stays.id),
		env.DB.prepare("UPDATE entries SET meta = ?, deleted_at = ? WHERE id = ?").bind(
			kept,
			at,
			goes.id,
		),
		...links.map((id) =>
			env.DB.prepare("INSERT OR IGNORE INTO links (a, b, created_at) VALUES (?, ?, ?)").bind(
				...pair(stays.id, id),
				at,
			),
		),
	]);
	return { id: stays.id, gone: goes.id };
}

/** Puts both notes back. Null if the merged one was changed since, because undoing would lose that. */
export async function unmerge(env: Bindings, gone: string): Promise<string | null> {
	const row = await env.DB.prepare("SELECT * FROM entries WHERE id = ? AND deleted_at IS NOT NULL")
		.bind(gone)
		.first<EntryRow>();
	const { merged, ...meta } = row ? part(row).meta : ({} as Meta);
	if (!merged) {
		return null;
	}
	const now = await env.DB.prepare("SELECT updated_at FROM live WHERE id = ?")
		.bind(merged.into)
		.first<{ updated_at: number }>();
	if (now?.updated_at !== merged.at) {
		return null;
	}
	await env.DB.batch([
		env.DB.prepare(
			"UPDATE entries SET body = ?, extra = ?, meta = ?, created_at = ?, updated_at = ? WHERE id = ?",
		).bind(
			merged.body,
			merged.extra,
			JSON.stringify(merged.meta),
			merged.created_at,
			Date.now(),
			merged.into,
		),
		env.DB.prepare("UPDATE entries SET meta = ?, deleted_at = NULL WHERE id = ?").bind(
			JSON.stringify(meta),
			gone,
		),
		...merged.links.map((id) =>
			env.DB.prepare("DELETE FROM links WHERE a = ? AND b = ?").bind(...pair(merged.into, id)),
		),
	]);
	return merged.into;
}
