import { Hono } from "hono";
import type { Context } from "hono";
import { bodyLimit } from "hono/body-limit";
import { answer, CLOSE, index, LOOSE, nearest, searchableText, transcribe } from "./ai.ts";
import { forgetOld, login, logout, logoutEverywhere, requireSession } from "./auth.ts";
import { findBooks, findChapters } from "./books.ts";
import { allowed, overLimit, ownSiteOnly } from "./limits.ts";
import {
	addOptions,
	addPasskey,
	listPasskeys,
	openOptions,
	openWithPasskey,
	removePasskey,
} from "./passkeys.ts";
import { fillFind, findMeta, knownFind } from "./finds.ts";
import { canMerge } from "../client/merge.ts";
import { merge, unmerge } from "./merge.ts";
import { fillProblem, findProblem, isSlug } from "./problems.ts";
import { destroy, discard, emptyOld, KEEP_DAYS, listTrash, restore } from "./trash.ts";
import type { Bindings, EntryRow } from "./types.ts";
import { fillVideo, findVideo, isVideoId } from "./videos.ts";

type C = Context<{ Bindings: Bindings }>;

const KINDS = new Set(["book", "chapter", "video", "problem", "note", "snippet", "find"]);
const UUID = /^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i;
const ROLES = new Set(["pdf", "media"]);
const MAX_UPLOAD = 100 * 1024 * 1024; // the request limit on Cloudflare Free and Pro
const MAX_META = 1_500_000; // a D1 row holds 2 MB
const STOP = new Set(
	"about after also and any are because been but can could does each for from has have how into its just like more most not one only other our out over should some such than that the their them then there these they this those through too use used using very was were what when where which while who why will with would you your http https www com chapter first book note notes video part".split(
		" ",
	),
);

const SELECT = `SELECT e.*, p.title AS parent_title, p.kind AS parent_kind, g.title AS grand_title,
	(SELECT count(*) FROM links l JOIN live o ON o.id = CASE WHEN l.a = e.id THEN l.b ELSE l.a END
		WHERE l.a = e.id OR l.b = e.id) AS links,
	(SELECT count(*) FROM live s WHERE s.kind = 'snippet' AND (s.parent_id = e.id
		OR s.parent_id IN (SELECT id FROM live c WHERE c.parent_id = e.id AND c.kind = 'chapter'))) AS snippets,
	(SELECT json_group_array(json_object('id', f.id, 'role', f.role, 'name', f.name, 'mime', f.mime, 'size', f.size))
		FROM files f WHERE f.entry_id = e.id) AS files,
	CASE WHEN e.kind = 'problem' THEN (SELECT json_group_array(json_array(s.created_at, json_extract(s.meta, '$.result')))
		FROM live s WHERE s.parent_id = e.id AND json_extract(s.meta, '$.result') IS NOT NULL) END AS tries,
	CASE WHEN e.kind = 'note' THEN (SELECT json_group_array(json_array(type, size)) FROM (
		SELECT json_extract(s.meta, '$.type') AS type, min(length(s.body) + length(s.extra), 400) AS size
		FROM live s WHERE s.parent_id = e.id AND s.kind = 'snippet' ORDER BY s.created_at LIMIT 8)) END AS lines
	FROM live e LEFT JOIN live p ON p.id = e.parent_id LEFT JOIN live g ON g.id = p.parent_id`;

/** What you save. Notes and chapters sit inside these. */
const THING = "e.kind IN ('note', 'book', 'video', 'problem')";
/** A thing's first topic is its own column. Any others are in its meta. */
const ABOUT = `(e.topic = ? OR EXISTS (SELECT 1 FROM json_each(e.meta, '$.topics') WHERE value = ?))`;

const shape = ({ tries, lines, ...row }: EntryRow) => ({
	...row,
	// What is on a page, in order: the kind of each note and how long it is. Enough to draw a tiny copy of it.
	...(lines && { lines: JSON.parse(lines) as Array<[type: string | null, size: number]> }),
	// When a problem was tried and how it went, so any list can say if it's time to solve it again.
	...(tries && { tries: JSON.parse(tries) as Array<[at: number, result: string]> }),
	meta: JSON.parse(row.meta) as object,
	files: JSON.parse(row.files ?? "[]") as Array<{ id: string; role: string }>,
});

const getEntry = (env: Bindings, id: string) =>
	env.DB.prepare(`${SELECT} WHERE e.id = ?`).bind(id).first<EntryRow>();

async function getMany(env: Bindings, ids: Array<string>): Promise<Array<EntryRow>> {
	if (!ids.length) {
		return [];
	}
	const { results } = await env.DB.prepare(
		`${SELECT} WHERE e.id IN (SELECT value FROM json_each(?))`,
	)
		.bind(JSON.stringify(ids))
		.all<EntryRow>();
	const by = new Map(results.map((r) => [r.id, r]));
	return ids.flatMap((id) => by.get(id) ?? []);
}

/** The entry plus everything under it. */
async function subtree(env: Bindings, id: string): Promise<Array<string>> {
	const { results } = await env.DB.prepare(
		`WITH RECURSIVE t(id) AS (SELECT ? UNION SELECT e.id FROM entries e JOIN t ON e.parent_id = t.id) SELECT id FROM t`,
	)
		.bind(id)
		.all<{ id: string }>();
	return results.map((r) => r.id);
}

async function ancestors(env: Bindings, id: string): Promise<Array<EntryRow>> {
	const { results } = await env.DB.prepare(
		`WITH RECURSIVE t(id, depth) AS (SELECT parent_id, 1 FROM entries WHERE id = ?
			UNION SELECT e.parent_id, t.depth + 1 FROM entries e JOIN t ON e.id = t.id WHERE e.parent_id IS NOT NULL)
			SELECT x.*, t.depth FROM t JOIN (${SELECT}) x ON x.id = t.id ORDER BY t.depth DESC`,
	)
		.bind(id)
		.all<EntryRow>();
	return results;
}

/** Turn typed text into a safe FTS query. "all" for search, "any" for finding related things. */
function ftsQuery(text: string, how: "all" | "any"): string {
	const words = [...new Set(text.toLowerCase().match(/[\p{L}\p{N}]+/gu) ?? [])];
	if (how === "all") {
		return words
			.slice(0, 12)
			.map((w) => `"${w}"*`)
			.join(" ");
	}
	return words
		.filter((w) => w.length > 2 && !STOP.has(w) && !/^\d+$/.test(w))
		.slice(0, 24)
		.map((w) => `"${w}"`)
		.join(" OR ");
}

async function keywordIds(
	env: Bindings,
	query: string,
	limit: number,
	kind = "",
): Promise<Array<string>> {
	if (!query) {
		return [];
	}
	const { results } = await env.DB.prepare(
		`SELECT e.id FROM entries_fts JOIN entries e ON e.rowid = entries_fts.rowid
			WHERE entries_fts MATCH ? AND e.deleted_at IS NULL AND ? IN ('', e.kind) ORDER BY bm25(entries_fts, 5.0, 1.0, 1.0) LIMIT ?`,
	)
		.bind(query, kind, limit)
		.all<{ id: string }>();
	return results.map((r) => r.id);
}

/** Exact words first, then things that mean the same. */
async function search(env: Bindings, q: string, limit: number, kind = ""): Promise<Array<string>> {
	const [words, meaning] = await Promise.all([
		keywordIds(env, ftsQuery(q, "all"), limit, kind),
		nearest(env, q, 20),
	]);
	return [...new Set([...words, ...(meaning ?? [])])].slice(0, limit);
}

/** Closest in meaning first, then shared words. New entries take a few minutes to reach the meaning index. */
async function similar(env: Bindings, text: string, minScore: number): Promise<string[]> {
	const [meaning, words] = await Promise.all([
		nearest(env, text, 20, minScore),
		keywordIds(env, ftsQuery(text, "any"), 30),
	]);
	return [...new Set([...(meaning ?? []), ...words])];
}

const bad = (c: C, message: string, status: 400 | 404 | 413 = 400) =>
	c.json({ error: message }, status);

async function topicSaved(env: Bindings, topic: string | null): Promise<void> {
	if (!topic) {
		return;
	}
	await env.DB.prepare(
		"INSERT OR IGNORE INTO topics (name, position) SELECT ?, coalesce(max(position), 0) + 1 FROM topics",
	)
		.bind(topic)
		.run();
}

const cleanTopic = (value: unknown): string | null =>
	typeof value === "string" && value.trim() ? value.trim().slice(0, 60) : null;

/** The topics after the first, without repeats. */
const moreTopics = (value: unknown, first: string | null): Array<string> =>
	Array.isArray(value)
		? [...new Set(value.map(cleanTopic).filter((t) => t !== null))]
				.filter((t) => t !== first)
				.slice(0, 20)
		: [];

const app = new Hono<{ Bindings: Bindings }>().basePath("/api");

app.onError((error, c) => {
	console.error(error);
	return c.json({ error: "Something went wrong on the server. Try again." }, 500);
});
app.use("*", ownSiteOnly);

// Open to strangers, so these only ever read something small.
const small = bodyLimit({
	maxSize: 16 * 1024,
	onError: (c) => c.json({ error: "Too large." }, 413),
});
app.post("/login", small, login);
app.post("/logout", small, logout);
app.post("/passkeys/open/options", small, openOptions);
app.post("/passkeys/open", small, openWithPasskey);
app.use("*", requireSession);

app.get("/passkeys", listPasskeys);
app.post("/passkeys/options", addOptions);
app.post("/passkeys", addPasskey);
app.delete("/passkeys/:id", removePasskey);

app.post("/logout/everywhere", logoutEverywhere);

app.get("/session", (c) =>
	c.json({ ok: true, ai: Boolean(c.env.AI), locked: Boolean(c.env.APP_PASSCODE) }),
);

app.get("/topics", async (c) => {
	const { results } = await c.env.DB.prepare(
		`SELECT t.name, (SELECT count(*) FROM live e WHERE ${ABOUT.replaceAll("?", "t.name")} AND ${THING}) AS count
			FROM topics t ORDER BY t.position, t.name`,
	).all();
	return c.json(results);
});

app.post("/topics", async (c) => {
	const topic = cleanTopic((await c.req.json<{ name?: unknown }>()).name);
	if (!topic) {
		return bad(c, "Give the topic a name.");
	}
	await topicSaved(c.env, topic);
	return c.json({ name: topic }, 201);
});

app.get("/entries", async (c) => {
	const where: Array<string> = [];
	const args: Array<string | number> = [];
	for (const [param, column] of [
		["kind", "e.kind"],
		["parent", "e.parent_id"],
	] as const) {
		const value = c.req.query(param);
		if (value) {
			where.push(`${column} = ?`);
			args.push(value);
		}
	}
	const topic = c.req.query("topic");
	if (topic) {
		where.push(ABOUT, THING);
		args.push(topic, topic);
	}
	const after = Number(c.req.query("after"));
	if (after) {
		where.push("e.created_at >= ?");
		args.push(after);
	}
	const before = Number(c.req.query("before"));
	if (before) {
		where.push("e.created_at < ?");
		args.push(before);
	}
	if (!c.req.query("kind")) {
		// Finds have a side of their own, so they never mix with notes unless asked for.
		where.push("e.kind != 'find'");
	}
	// A topic or shelf shows all of what it holds. Everything else comes a page at a time.
	const shelf = topic || ["book", "video", "problem", "find"].includes(c.req.query("kind") ?? "");
	const { results } = await c.env.DB.prepare(
		`${SELECT} ${where.length ? `WHERE ${where.join(" AND ")}` : ""} ORDER BY e.created_at DESC LIMIT ${shelf ? 2000 : 200}`,
	)
		.bind(...args)
		.all<EntryRow>();
	return c.json(results.map(shape));
});

/** When you added each thing and wrote each note, oldest first. */
app.get("/history", async (c) => {
	const times = async (which: string) => {
		const rows = await c.env.DB.prepare(
			`SELECT created_at AS at FROM live WHERE ${which} ORDER BY created_at`,
		).all<{ at: number }>();
		return rows.results.map((r) => r.at);
	};
	const [things, notes] = await Promise.all([
		times("parent_id IS NULL AND kind IN ('book', 'video', 'problem', 'note')"),
		times("kind = 'snippet'"),
	]);
	return c.json({ things, notes });
});

app.get("/entries/:id", async (c) => {
	const id = c.req.param("id");
	const entry = await getEntry(c.env, id);
	if (!entry) {
		return bad(c, "This no longer exists.", 404);
	}
	if (entry.kind === "video") {
		c.executionCtx.waitUntil(fillVideo(c.env, id));
	}
	if (entry.kind === "problem") {
		c.executionCtx.waitUntil(fillProblem(c.env, id));
	}
	if (entry.kind === "find") {
		c.executionCtx.waitUntil(fillFind(c.env, id));
	}
	const [trail, children, linked] = await Promise.all([
		ancestors(c.env, id),
		c.env.DB.prepare(`${SELECT} WHERE e.parent_id = ? ORDER BY e.position, e.created_at`)
			.bind(id)
			.all<EntryRow>(),
		// Links made on a snippet inside this entry count as links of the entry too.
		c.env.DB.prepare(
			`WITH own(id) AS (SELECT ?1 UNION SELECT id FROM live WHERE parent_id = ?1 AND kind = 'snippet')
				SELECT CASE WHEN l.a IN (SELECT id FROM own) THEN l.b ELSE l.a END AS id,
				CASE WHEN l.a IN (SELECT id FROM own) THEN l.a ELSE l.b END AS via
				FROM links l WHERE l.a IN (SELECT id FROM own) OR l.b IN (SELECT id FROM own) ORDER BY l.created_at DESC`,
		)
			.bind(id)
			.all<{ id: string; via: string }>(),
	]);
	const via = new Map(linked.results.map((l) => [l.id, l.via]));
	const links = await getMany(c.env, [...via.keys()]);
	return c.json({
		entry: shape(entry),
		trail: trail.map(shape),
		chapters: children.results.filter((r) => r.kind !== "snippet").map(shape),
		snippets: children.results.filter((r) => r.kind === "snippet").map(shape),
		links: links.map((r) => ({ ...shape(r), via: via.get(r.id) })),
	});
});

type EntryInput = {
	id?: unknown;
	kind?: unknown;
	parent_id?: unknown;
	topic?: unknown;
	title?: unknown;
	body?: unknown;
	extra?: unknown;
	meta?: unknown;
	position?: unknown;
};

app.post("/entries", async (c) => {
	const input = await c.req.json<EntryInput>();
	const kind = String(input.kind);
	if (!KINDS.has(kind)) {
		return bad(c, "Unknown kind of page.");
	}
	const parentId = typeof input.parent_id === "string" ? input.parent_id : null;
	const parent = parentId ? await getEntry(c.env, parentId) : null;
	if (parentId && !parent) {
		return bad(c, "The page this belongs to no longer exists.", 404);
	}
	if (kind === "chapter" && parent?.kind !== "book") {
		return bad(c, "Chapters belong to a book.");
	}
	const topic = parent ? parent.topic : cleanTopic(input.topic);
	const { topics, ...given } = (input.meta ?? {}) as { url?: unknown; topics?: unknown };
	const more = moreTopics(topics, topic);
	if (more.length) {
		Object.assign(given, { topics: more });
	}
	const meta = JSON.stringify(kind === "find" ? findMeta(given) : given);
	const body = typeof input.body === "string" ? input.body : "";
	if (meta.length + body.length > MAX_META) {
		return bad(c, "That's too large for one note. Split it, or attach it as a file.", 413);
	}
	for (const t of [topic, ...more]) {
		await topicSaved(c.env, t);
	}
	// The Mac app picks the id itself, so retrying a capture after a dropped connection can't save it twice.
	const id =
		typeof input.id === "string" && UUID.test(input.id)
			? input.id.toLowerCase()
			: crypto.randomUUID();
	const same = kind === "find" ? await knownFind(c.env, id, meta, body) : null;
	if (same) {
		return c.json(shape((await getEntry(c.env, same))!), 201);
	}
	const now = Date.now();
	await c.env.DB.prepare(
		`INSERT OR IGNORE INTO entries (id, kind, parent_id, topic, title, body, extra, meta, position, created_at, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
	)
		.bind(
			id,
			kind,
			parentId,
			topic,
			typeof input.title === "string" ? input.title.trim().slice(0, 300) : "",
			body,
			typeof input.extra === "string" ? input.extra.slice(0, 20_000) : "",
			meta,
			Number(input.position) || 0,
			now,
			now,
		)
		.run();
	const saved = await getEntry(c.env, id);
	if (!saved) {
		// A retry of something that has since been moved to the trash. It arrived, so stop the retrying.
		return c.json({ id, kind, parent_id: parentId, topic, meta: {}, files: [] }, 201);
	}
	c.executionCtx.waitUntil(index(c.env, id));
	if (kind === "video") {
		c.executionCtx.waitUntil(fillVideo(c.env, id));
	}
	if (kind === "problem") {
		c.executionCtx.waitUntil(fillProblem(c.env, id));
	}
	if (kind === "find") {
		c.executionCtx.waitUntil(fillFind(c.env, id));
	}
	return c.json(shape(saved), 201);
});

app.patch("/entries/:id", async (c) => {
	const id = c.req.param("id");
	const entry = await getEntry(c.env, id);
	if (!entry) {
		return bad(c, "This no longer exists.", 404);
	}
	const input = await c.req.json<EntryInput>();
	const title = typeof input.title === "string" ? input.title.trim().slice(0, 300) : entry.title;
	const body = typeof input.body === "string" ? input.body : entry.body;
	const extra = typeof input.extra === "string" ? input.extra : entry.extra;
	const old = JSON.parse(entry.meta) as { topics?: unknown };
	const topic = "topic" in input ? cleanTopic(input.topic) : entry.topic;
	const more = moreTopics((input.meta as typeof old | undefined)?.topics ?? old.topics, topic);
	const meta =
		input.meta || "topic" in input
			? JSON.stringify({
					...old,
					...(input.meta as object | undefined),
					topics: more.length ? more : undefined,
					// You picked a tab, so Margin no longer has to.
					...((input.meta as { type?: unknown } | undefined)?.type !== undefined && {
						auto: undefined,
					}),
				})
			: entry.meta;
	if (meta.length + body.length + extra.length > MAX_META) {
		return bad(c, "That's too large for one note. Split it, or attach it as a file.", 413);
	}
	await c.env.DB.prepare(
		"UPDATE entries SET title = ?, body = ?, extra = ?, meta = ?, updated_at = ? WHERE id = ?",
	)
		.bind(title, body, extra, meta, Date.now(), id)
		.run();
	for (const t of more) {
		await topicSaved(c.env, t);
	}
	if ("topic" in input) {
		await topicSaved(c.env, topic);
		// Chapters and snippets always carry the topic of the thing they sit in.
		await c.env.DB.prepare(
			"UPDATE entries SET topic = ? WHERE id IN (SELECT value FROM json_each(?))",
		)
			.bind(topic, JSON.stringify(await subtree(c.env, id)))
			.run();
	}
	if (title !== entry.title || body !== entry.body || extra !== entry.extra) {
		c.executionCtx.waitUntil(index(c.env, id));
	}
	return c.json(shape((await getEntry(c.env, id))!));
});

/** Joins a note with a later one from the same page. The answer names the one that went to the trash. */
app.post("/entries/:id/merge", async (c) => {
	const { with: other } = await c.req.json<{ with?: unknown }>();
	const [a, b] = await getMany(c.env, [c.req.param("id"), String(other)]);
	if (!a || !b) {
		return bad(c, "One of these notes no longer exists.", 404);
	}
	const [x, y] = [shape(a), shape(b)];
	if (a.kind !== "snippet" || b.kind !== "snippet" || a.parent_id !== b.parent_id) {
		return bad(c, "Only notes on the same page can be merged.");
	}
	if (!canMerge(x, y)) {
		return bad(c, "These two can't be one note.");
	}
	const done = await merge(c.env, a, b, MAX_META);
	if (!done) {
		return bad(c, "Together these are too large for one note.", 413);
	}
	c.executionCtx.waitUntil(index(c.env, done.id));
	return c.json({ ...shape((await getEntry(c.env, done.id))!), gone: done.gone });
});
app.post("/entries/:id/unmerge", async (c) => {
	const id = await unmerge(c.env, c.req.param("id"));
	if (!id) {
		return bad(c, "This note changed since. The other one is still in the trash.");
	}
	c.executionCtx.waitUntil(index(c.env, id));
	return c.json({ ok: true, id });
});

app.delete("/entries/:id", async (c) => {
	await discard(c.env, c.req.param("id"));
	return c.json({ ok: true, keptDays: KEEP_DAYS });
});

app.get("/trash", async (c) => {
	const rows = await listTrash(c.env);
	return c.json({ days: KEEP_DAYS, entries: rows.map(shape) });
});
app.post("/trash/:id/restore", async (c) =>
	(await restore(c.env, c.req.param("id")))
		? c.json({ ok: true })
		: bad(c, "This is no longer in the trash.", 404),
);
app.delete("/trash/:id", async (c) => {
	if (!(await allowed(c.env, "destroyed"))) {
		return overLimit(c, "deleting for good");
	}
	await destroy(c.env, [c.req.param("id")]);
	return c.json({ ok: true });
});

app.put("/entries/:id/files/:role", async (c) => {
	const { id, role } = c.req.param();
	const size = Number(c.req.header("content-length"));
	const mime = c.req.header("content-type")?.split(";")[0] ?? "application/octet-stream";
	if (!ROLES.has(role)) {
		return bad(c, "Unknown file role.");
	}
	if (role === "pdf" && mime !== "application/pdf") {
		return bad(c, "Choose a PDF file.");
	}
	if (!size || !c.req.raw.body) {
		return bad(c, "That file is empty.");
	}
	if (size > MAX_UPLOAD) {
		return bad(c, "Files can be up to 100 MB. Try splitting or compressing it.", 413);
	}
	const entry = await getEntry(c.env, id);
	if (!entry) {
		return bad(c, "This no longer exists.", 404);
	}
	if (!(await allowed(c.env, "uploads", size))) {
		return overLimit(c, "uploads");
	}
	const old = await c.env.DB.prepare("SELECT id FROM files WHERE entry_id = ? AND role = ?")
		.bind(id, role)
		.first<{ id: string }>();
	const fileId = crypto.randomUUID();
	const readable =
		// A skill's words are in the same place, so a picture added to one is left unread.
		(entry.kind === "snippet" || (entry.kind === "find" && !entry.extra)) &&
		mime.startsWith("image/") &&
		mime !== "image/svg+xml" &&
		mime !== "image/gif" &&
		size < 8_000_000;
	const bytes = readable ? await c.req.arrayBuffer() : null;
	await c.env.FILES.put(fileId, bytes ?? c.req.raw.body, { httpMetadata: { contentType: mime } });
	const name = decodeURIComponent(c.req.query("name") ?? "file").slice(0, 200);
	await c.env.DB.prepare(
		"INSERT OR REPLACE INTO files (id, entry_id, role, name, mime, size) VALUES (?, ?, ?, ?, ?, ?)",
	)
		.bind(fileId, id, role, name, mime, size)
		.run();
	if (old) {
		c.executionCtx.waitUntil(c.env.FILES.delete(old.id));
	}
	if (bytes && c.env.AI && (await allowed(c.env, "pictures"))) {
		c.executionCtx.waitUntil(transcribe(c.env, id, bytes, mime));
	}
	return c.json(shape((await getEntry(c.env, id))!), 201);
});

app.get("/files/:id", async (c) => {
	const object = await c.env.FILES.get(c.req.param("id"), {
		range: c.req.raw.headers,
		onlyIf: c.req.raw.headers,
	});
	if (!object) {
		return bad(c, "This file no longer exists.", 404);
	}
	const headers = new Headers({
		etag: object.httpEtag,
		"accept-ranges": "bytes",
		"cache-control": "private, max-age=31536000, immutable",
		// Uploaded HTML must never run as part of this app.
		"content-security-policy":
			"sandbox; default-src 'none'; style-src 'unsafe-inline'; img-src data:",
		"x-content-type-options": "nosniff",
	});
	object.writeHttpMetadata(headers);
	if (headers.get("content-type")?.includes("html")) {
		headers.set("content-type", "text/plain; charset=utf-8");
	}
	if (!("body" in object)) {
		return new Response(null, { status: 304, headers });
	}
	const range = object.range as { offset?: number; length?: number } | undefined;
	if (c.req.header("range") && range) {
		const start = range.offset ?? 0;
		const length = range.length ?? object.size - start;
		headers.set("content-range", `bytes ${start}-${start + length - 1}/${object.size}`);
		headers.set("content-length", String(length));
		return new Response(object.body, { status: 206, headers });
	}
	headers.set("content-length", String(object.size));
	return new Response(object.body, { headers });
});

app.post("/links", async (c) => {
	const { a, b } = await c.req.json<{ a: string; b: string }>();
	if (typeof a !== "string" || typeof b !== "string" || a === b) {
		return bad(c, "Pick two different things to link.");
	}
	if ((await getMany(c.env, [a, b])).length !== 2) {
		return bad(c, "One of these no longer exists.", 404);
	}
	const [x, y] = [a, b].sort();
	await c.env.DB.prepare("INSERT OR IGNORE INTO links (a, b, created_at) VALUES (?, ?, ?)")
		.bind(x, y, Date.now())
		.run();
	return c.json({ ok: true }, 201);
});

app.delete("/links/:a/:b", async (c) => {
	const [x, y] = [c.req.param("a"), c.req.param("b")].sort();
	await c.env.DB.prepare("DELETE FROM links WHERE a = ? AND b = ?").bind(x, y).run();
	return c.json({ ok: true });
});

/** Things elsewhere in the library that look related to this entry but aren't linked yet. */
app.get("/entries/:id/related", async (c) => {
	const id = c.req.param("id");
	const entry = await getEntry(c.env, id);
	if (!entry) {
		return bad(c, "This no longer exists.", 404);
	}
	const [trail, below, own] = await Promise.all([
		ancestors(c.env, id),
		subtree(c.env, id),
		c.env.DB.prepare(
			"SELECT title, body, extra FROM live WHERE parent_id = ? AND kind = 'snippet' ORDER BY created_at DESC LIMIT 8",
		)
			.bind(id)
			.all<EntryRow>(),
	]);
	const text = [entry, ...own.results].map(searchableText).join("\n");
	const ids = await similar(c.env, text, CLOSE);
	const { results: linked } = await c.env.DB.prepare(
		`SELECT a, b FROM links WHERE a IN (SELECT value FROM json_each(?1)) OR b IN (SELECT value FROM json_each(?1))`,
	)
		.bind(JSON.stringify(below))
		.all<{ a: string; b: string }>();
	const skip = new Set([...below, ...trail.map((t) => t.id), ...linked.flatMap((l) => [l.a, l.b])]);
	const rows = await getMany(
		c.env,
		ids.filter((x) => !skip.has(x)),
	);
	// The other notes on this page and the other chapters of this book are already a click away.
	const siblings = rows.filter(
		(r) =>
			(!r.parent_id || r.parent_id !== entry.parent_id) &&
			// Notes suggest notes, and finds suggest finds.
			(r.kind === "find") === (entry.kind === "find"),
	);
	return c.json(siblings.slice(0, 6).map(shape));
});

app.get("/search", async (c) => {
	const q = (c.req.query("q") ?? "").slice(0, 300);
	const kind = c.req.query("kind") ?? "";
	const rows = await getMany(c.env, await search(c.env, q, 60, kind));
	return c.json(rows.filter((r) => !kind || r.kind === kind).map(shape));
});

app.post("/ask", async (c) => {
	const { question } = await c.req.json<{ question?: unknown }>();
	if (typeof question !== "string" || !question.trim()) {
		return bad(c, "Type a question first.");
	}
	if (!c.env.AI) {
		return bad(c, "Asking your notes works once the app is on Cloudflare.");
	}
	if (!(await allowed(c.env, "questions"))) {
		return overLimit(c, "questions");
	}
	const ids = (await similar(c.env, question, LOOSE)).slice(0, 14);
	const sources = (await getMany(c.env, ids)).filter((s) => searchableText(s).length > 20);
	if (!sources.length) {
		return c.json({ answer: "Nothing in your notes covers this yet.", sources: [] });
	}
	const notes = sources
		.map((s, i) => `[${i + 1}] ${s.parent_title ?? ""}\n${searchableText(s).slice(0, 2500)}`)
		.join("\n\n");
	return c.json({
		answer: await answer(c.env, question.slice(0, 1000), notes),
		sources: sources.map(shape),
	});
});

app.get("/books", async (c) => {
	const q = (c.req.query("q") ?? "").trim().slice(0, 200);
	if (q.length < 3) {
		return c.json([]);
	}
	const books = await findBooks(q);
	return books
		? c.json(books)
		: bad(c, "Book search isn't answering. You can still type the details.");
});
app.get("/books/:key/chapters", async (c) => {
	const key = c.req.param("key");
	const title = (c.req.query("title") ?? "").slice(0, 300);
	if (!/^OL\d+W$/.test(key) || !title) {
		return bad(c, "Pick a book from the list.");
	}
	return c.json(await findChapters(key, title, (c.req.query("author") ?? "").slice(0, 200)));
});

app.get("/youtube/:id", async (c) => {
	const id = c.req.param("id");
	return isVideoId(id) ? c.json(await findVideo(id)) : bad(c, "That isn't a YouTube video.");
});

app.get("/leetcode/:slug", async (c) => {
	const slug = c.req.param("slug");
	return isSlug(slug) ? c.json(await findProblem(slug)) : bad(c, "That isn't a LeetCode problem.");
});

app.notFound((c) => c.json({ error: "Not found." }, 404));

export default {
	fetch: app.fetch,
	scheduled: async (_event, env) => {
		await Promise.all([emptyOld(env), forgetOld(env)]);
	},
} satisfies ExportedHandler<Bindings>;
