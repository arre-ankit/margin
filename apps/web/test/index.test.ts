import { applyD1Migrations, createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { beforeAll, expect, inject, it } from "vite-plus/test";
import worker from "../server/index.ts";
import { emptyOld } from "../server/trash.ts";
import type { Bindings } from "../server/types.ts";

beforeAll(() => applyD1Migrations(env.DB, inject("migrations")));

async function call(
	path: string,
	method = "GET",
	body?: unknown,
	extra: Partial<Bindings> = {},
	cookie = "",
) {
	const ctx = createExecutionContext();
	const request = new Request(`https://example.com/api${path}`, {
		method,
		headers: { cookie, ...(body ? { "content-type": "application/json" } : null) },
		body: body ? JSON.stringify(body) : null,
	});
	const response = await worker.fetch(request, { DB: env.DB, FILES: env.FILES, ...extra }, ctx);
	await waitOnExecutionContext(ctx);
	return response;
}
const add = async (entry: object) =>
	await (await call("/entries", "POST", entry)).json<{ id: string; topic: string }>();

it("stays locked until the right passcode is given", async () => {
	const lock = { APP_PASSCODE: "correct horse battery" };
	expect((await call("/entries", "GET", undefined, lock)).status).toBe(401);
	expect(
		(await call("/entries", "GET", undefined, lock, "margin_session=9999999999999.forged")).status,
	).toBe(401);
	expect((await call("/login", "POST", { passcode: "wrong" }, lock)).status).toBe(401);
	const ok = await call("/login", "POST", { passcode: lock.APP_PASSCODE }, lock);
	const cookie = ok.headers.get("set-cookie")!;
	expect(cookie).toContain("HttpOnly");
	expect((await call("/entries", "GET", undefined, lock, cookie.split(";")[0])).status).toBe(200);
	for (let i = 0; i < 8; i++) {
		await call("/login", "POST", { passcode: "wrong" }, lock);
	}
	expect((await call("/login", "POST", { passcode: lock.APP_PASSCODE }, lock)).status).toBe(429);
});

it("finds a book's section on the same idea, links it both ways, and forgets it on delete", async () => {
	const book = await add({ kind: "book", title: "A book", topic: "System design" });
	const chapter = await add({ kind: "chapter", parent_id: book.id, title: "Message queues" });
	expect(chapter.topic).toBe("System design");
	const note = await add({
		kind: "snippet",
		parent_id: chapter.id,
		extra: "A queue decouples producers",
		meta: { type: "quote", anchor: { page: 4 } },
	});
	const video = await add({ kind: "video", title: "Queues explained" });

	const related = await (await call(`/entries/${video.id}/related`)).json<{ id: string }[]>();
	expect(related.map((r) => r.id)).toContain(chapter.id);

	await call("/links", "POST", { a: video.id, b: note.id });
	type Page = { links: { id: string }[] };
	const fromVideo = await (await call(`/entries/${video.id}`)).json<Page>();
	const fromChapter = await (await call(`/entries/${chapter.id}`)).json<Page>();
	expect(fromVideo.links.map((l) => l.id)).toEqual([note.id]);
	expect(fromChapter.links.map((l) => l.id)).toEqual([video.id]);

	await call(`/entries/${book.id}`, "DELETE");
	expect((await call(`/entries/${note.id}`)).status).toBe(404);
	expect((await (await call(`/entries/${video.id}`)).json<Page>()).links).toEqual([]);
	expect(await (await call("/search?q=decouples")).json()).toEqual([]);
});

it("saves a retried Mac capture once", async () => {
	const id = "0F1E2D3C-4B5A-4978-8695-A4B3C2D1E0F1";
	const capture = {
		id,
		kind: "snippet",
		extra: "Percentiles beat averages",
		meta: { type: "quote" },
	};
	const first = await add(capture);
	const again = await add(capture);
	expect(first.id).toBe(id.toLowerCase());
	expect(again.id).toBe(first.id);
	expect(await (await call("/search?q=percentiles")).json()).toHaveLength(1);
});

it("keeps deleted things for 30 days, restores them whole, and only then removes them", async () => {
	type Trash = { entries: Array<{ id: string; inside: number }> };
	const trash = async () => (await (await call("/trash")).json<Trash>()).entries;
	const visible = async (id: string) => (await call(`/entries/${id}`)).status === 200;
	const book = await add({ kind: "book", title: "Trash book" });
	const chapter = await add({ kind: "chapter", parent_id: book.id, title: "Tombstones" });
	const early = await add({ kind: "snippet", parent_id: chapter.id, body: "deleted earlier" });
	const note = await add({ kind: "snippet", parent_id: chapter.id, body: "kept zanzibar" });
	const other = await add({ kind: "note", title: "Elsewhere" });
	await call("/links", "POST", { a: note.id, b: other.id });
	await env.DB.prepare(
		"INSERT INTO files VALUES ('trash-file', ?, 'media', 'a.png', 'image/png', 3)",
	)
		.bind(note.id)
		.run();
	await env.FILES.put("trash-file", "abc");

	await call(`/entries/${early.id}`, "DELETE");
	await env.DB.prepare("UPDATE entries SET deleted_at = deleted_at - 1000 WHERE id = ?")
		.bind(early.id)
		.run();
	await call(`/entries/${book.id}`, "DELETE");
	expect(await visible(note.id)).toBe(false);
	expect(await (await call("/search?q=zanzibar")).json()).toEqual([]);
	const linked = await (
		await call(`/entries/${other.id}`)
	).json<{ entry: { links: number }; links: object[] }>();
	expect([linked.entry.links, linked.links]).toEqual([0, []]);
	const mine = new Set([book.id, chapter.id, early.id, note.id]);
	const listed = (await trash()).filter((e) => mine.has(e.id));
	expect(listed.map((e) => e.id).sort()).toEqual([book.id, early.id].sort());
	expect(listed.find((e) => e.id === book.id)?.inside).toBe(2);

	// 29 days on it's all still there, file included.
	const day = 24 * 60 * 60_000;
	await emptyOld({ DB: env.DB, FILES: env.FILES }, Date.now() + 29 * day);
	expect(await env.FILES.head("trash-file")).not.toBeNull();

	// Restoring one thing brings back the pages it sits in; the rest of the book returns with the book.
	await call(`/trash/${book.id}/restore`, "POST");
	expect(await visible(note.id)).toBe(true);
	expect(await visible(early.id)).toBe(false);
	const again = await (await call(`/entries/${other.id}`)).json<{ links: { id: string }[] }>();
	expect(again.links.map((l) => l.id)).toEqual([note.id]);

	// Something that isn't in the trash can't be destroyed through it.
	await call(`/trash/${book.id}`, "DELETE");
	expect(await visible(book.id)).toBe(true);

	await call(`/entries/${chapter.id}`, "DELETE");
	await emptyOld({ DB: env.DB, FILES: env.FILES }, Date.now() + 31 * day);
	expect(await trash()).toEqual([]);
	expect(await env.FILES.head("trash-file")).toBeNull();
	expect(await visible(book.id)).toBe(true);
});

it("brings back the page when only a note inside it is restored", async () => {
	const page = await add({ kind: "note", title: "Parent" });
	const note = await add({ kind: "snippet", parent_id: page.id, body: "child" });
	const sibling = await add({ kind: "snippet", parent_id: page.id, body: "sibling" });
	await call(`/entries/${page.id}`, "DELETE");
	await call(`/trash/${note.id}/restore`, "POST");
	const status = async (id: string) => (await call(`/entries/${id}`)).status;
	expect([await status(page.id), await status(note.id), await status(sibling.id)]).toEqual([
		200, 200, 404,
	]);
	// A capture retried after its note was deleted is accepted, but doesn't undo the delete.
	expect(
		(await call("/entries", "POST", { id: sibling.id, kind: "snippet", body: "sibling" })).status,
	).toBe(201);
	expect(await status(sibling.id)).toBe(404);
});
