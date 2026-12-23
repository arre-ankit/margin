import { applyD1Migrations, createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { beforeAll, expect, inject, it } from "vite-plus/test";
import { canMerge } from "../client/merge.ts";
import worker from "../server/index.ts";
import { combine } from "../server/merge.ts";
import type { Part } from "../server/merge.ts";

beforeAll(() => applyD1Migrations(env.DB, inject("migrations")));

async function call(path: string, method = "GET", body?: unknown) {
	const ctx = createExecutionContext();
	const request = new Request(`https://example.com/api${path}`, {
		method,
		headers: body ? { "content-type": "application/json" } : {},
		body: body ? JSON.stringify(body) : null,
	});
	const response = await worker.fetch(request, { DB: env.DB, FILES: env.FILES }, ctx);
	await waitOnExecutionContext(ctx);
	return response;
}
type Note = Part & { files: Array<{ id: string }>; gone?: string };
const add = async (entry: object) => await (await call("/entries", "POST", entry)).json<Note>();
const read = async (id: string) =>
	(await (await call(`/entries/${id}`)).json<{ entry: Note }>()).entry;
const note = (id: string, meta: Part["meta"], extra = "", body = "", created_at = 1): Part => ({
	id,
	meta,
	extra,
	body,
	created_at,
});

it("turns a key idea above a passage into its heading", () => {
	const source = { app: "Claude", title: "Databases" };
	const made = combine(
		note("a", { type: "quote", key: true, source }, "problem"),
		note("b", { type: "quote", rich: true, source }, "This is an **update anomaly**.", "mine", 2),
	);
	expect(made).toMatchObject({
		id: "a",
		extra: "### problem\n\nThis is an **update anomaly**.",
		body: "mine",
		meta: { type: "quote", rich: true, source },
	});
	expect(made.meta.key).toBeUndefined();
});

it("keeps plain highlights plain, and remembers every place they came from", () => {
	const a = note("a", { type: "quote", source: { title: "One" } }, "2 * 3 * 4");
	const two = { title: "Two", url: "https://two.example/" };
	const made = combine(a, note("b", { type: "quote", source: two }, "- next"));
	expect(made.extra).toBe("2 * 3 * 4\n\n- next");
	expect(made.meta).toMatchObject({ source: { title: "One" }, sources: [two] });
	expect(made.meta.rich).toBeUndefined();
	// Next to formatted text, the plain half still reads exactly as it did.
	const shaped = combine(made, note("c", { type: "quote", rich: true, source: two }, "**bold**"));
	expect(shaped.extra).toBe("2 \\* 3 \\* 4\n\n\\- next\n\n**bold**");
	expect(shaped.meta.sources).toEqual([two]);
	expect(combine(note("n", { type: "quote" }, "1. one"), shaped).extra).toMatch(/^1\\. one/);
});

it("joins words, code and pictures", () => {
	const text = note("t", { type: "text" }, "", "why");
	const code = (id: string, language: string) => note(id, { type: "code", language }, "", "x = 1");
	const picture = note("p", { type: "image" }, "what it shows", "caption", 5);
	expect(combine(code("a", "Python"), code("b", "Python"))).toMatchObject({
		body: "x = 1\n\nx = 1",
		meta: { type: "code", language: "Python" },
	});
	expect(combine(code("a", "Python"), code("b", "Go"))).toMatchObject({
		body: "```python\nx = 1\n```\n\n```go\nx = 1\n```",
		meta: { type: "text" },
	});
	expect(combine(text, code("b", "Other")).body).toBe("why\n\n```\nx = 1\n```");
	expect(combine(note("q", { type: "quote" }, "said"), text)).toMatchObject({
		extra: "said",
		body: "why",
	});
	// The picture stays, in the place of whatever came first.
	expect(combine(text, picture)).toMatchObject({
		id: "p",
		created_at: 1,
		extra: "what it shows",
		body: "why\n\ncaption",
	});
	expect(combine(picture, note("q", { type: "quote" }, "a\nb")).body).toBe("caption\n\n> a\n> b");
	expect(canMerge(picture, { ...picture, id: "p2" })).toBe(false);
	expect(canMerge(text, { ...text, id: "t2", meta: { result: "alone" } })).toBe(false);
});

it("keeps the marks of both on the PDF", () => {
	const at = (id: string, page: number, n: number) =>
		note(id, { type: "quote", anchor: { page, rects: [n] } }, id);
	expect(combine(at("a", 4, 1), at("b", 4, 2)).meta.anchor).toEqual({ page: 4, rects: [1, 2] });
	expect(combine(at("a", 4, 1), at("b", 5, 2)).meta).toMatchObject({
		anchor: { page: 4 },
		also: [{ page: 5, rects: [2] }],
	});
});

it("changes what was kept, and finds it by its new words", async () => {
	const e = await add({ kind: "snippet", extra: "Orignal wrods", meta: { type: "quote" } });
	const saved = await call(`/entries/${e.id}`, "PATCH", { extra: "Quixotic words", body: "mine" });
	expect(await saved.json()).toMatchObject({ extra: "Quixotic words", body: "mine" });
	await call(`/entries/${e.id}`, "PATCH", { body: "only mine" });
	expect((await read(e.id)).extra).toBe("Quixotic words");
	expect(await (await call("/search?q=quixotic")).json()).toHaveLength(1);
	expect(await (await call("/search?q=wrods")).json()).toEqual([]);
});

it("merges two notes, moves their links, and undoes all of it", async () => {
	const page = await add({ kind: "note", title: "Data" });
	const other = await add({ kind: "note", title: "Elsewhere" });
	const mine = { kind: "snippet", parent_id: page.id };
	const words = await add({ ...mine, body: "above", meta: { type: "text" } });
	const picture = await add({ ...mine, body: "below", meta: { type: "image" } });
	const file = await call(`/entries/${picture.id}/files/media`, "PUT");
	expect(file.status).toBe(400);
	await env.DB.prepare(
		"INSERT INTO files VALUES ('merge-file', ?, 'media', 'a.png', 'image/png', 1)",
	)
		.bind(picture.id)
		.run();
	await call("/links", "POST", { a: words.id, b: other.id });
	const before = [await read(words.id), await read(picture.id)];
	const links = async () =>
		(await (await call(`/entries/${other.id}`)).json<{ links: Note[] }>()).links.map((l) => l.id);

	const made = await (
		await call(`/entries/${words.id}/merge`, "POST", { with: picture.id })
	).json<Note>();
	expect(made).toMatchObject({ id: picture.id, gone: words.id, body: "above\n\nbelow" });
	expect(made.files.map((f) => f.id)).toEqual(["merge-file"]);
	expect((await call(`/entries/${words.id}`)).status).toBe(404);
	expect(await links()).toEqual([picture.id]);

	expect((await call(`/entries/${words.id}/unmerge`, "POST")).status).toBe(200);
	const after = [await read(words.id), await read(picture.id)];
	const same = (n: Note) => [n.body, n.extra, n.meta, n.created_at, n.files];
	expect(after.map(same)).toEqual(before.map(same));
	expect(await links()).toEqual([words.id]);
	expect((await call(`/entries/${words.id}/unmerge`, "POST")).status).toBe(400);
});

it("won't undo over newer changes, or merge what doesn't belong together", async () => {
	const page = await add({ kind: "note", title: "One" });
	const mine = { kind: "snippet", parent_id: page.id, meta: { type: "text" } };
	const [a, b] = [await add({ ...mine, body: "a" }), await add({ ...mine, body: "b" })];
	const loose = await add({ kind: "snippet", body: "c", meta: { type: "text" } });
	const merge = async (x: string, y?: string) =>
		(await call(`/entries/${x}/merge`, "POST", { with: y })).status;
	expect(await merge(a.id, a.id)).toBe(400);
	expect(await merge(a.id, loose.id)).toBe(400);
	expect(await merge(a.id, page.id)).toBe(400);
	expect(await merge(a.id)).toBe(404);
	expect(await merge(a.id, b.id)).toBe(200);
	await new Promise((r) => setTimeout(r, 5));
	await call(`/entries/${a.id}`, "PATCH", { body: "changed" });
	expect((await call(`/entries/${b.id}/unmerge`, "POST")).status).toBe(400);
	expect((await read(a.id)).body).toBe("changed");
	// The other one can still be brought back by itself.
	expect((await call(`/trash/${b.id}/restore`, "POST")).status).toBe(200);
	expect((await read(b.id)).body).toBe("b");
});
