import { applyD1Migrations, createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { beforeAll, expect, inject, it } from "vite-plus/test";
import worker from "../src/index.ts";
import type { Bindings } from "../src/types.ts";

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
