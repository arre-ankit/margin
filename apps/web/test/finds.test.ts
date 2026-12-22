import { applyD1Migrations, createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, beforeAll, expect, inject, it, vi } from "vite-plus/test";
import { cleanLink, typeOfLink } from "../client/finds.ts";
import { readHead } from "../server/finds.ts";
import worker from "../server/index.ts";

beforeAll(() => applyD1Migrations(env.DB, inject("migrations")));
afterEach(() => vi.unstubAllGlobals());

async function call(path: string, method = "GET", body?: unknown) {
	const ctx = createExecutionContext();
	const request = new Request(`https://example.com/api${path}`, {
		method,
		body: body ? JSON.stringify(body) : null,
	});
	const response = await worker.fetch(request, { DB: env.DB, FILES: env.FILES }, ctx);
	await waitOnExecutionContext(ctx);
	return response;
}
type Saved = {
	id: string;
	kind: string;
	title: string;
	body: string;
	meta: { type?: string; url?: string };
	files: Array<{ id: string; mime: string }>;
};
const make = async (body: object) =>
	(await call("/entries", "POST", { kind: "find", ...body })).json<Saved>();
const read = async (id: string) =>
	(await (await call(`/entries/${id}`)).json<{ entry: Saved }>()).entry;
const list = async (path: string) => (await call(path)).json<Array<Saved>>();

const PAGE = `<html><head><title>Plain &amp; simple</title>
<meta property="og:title" content="Chairs &#8211; that&#39;s all"><meta property="og:image" content="/chair.png?a=1&amp;b=2">
</head><body><svg><title>An icon</title></svg></body></html>`;
const web = (page: () => Response) => {
	const ask = vi.fn((input: RequestInfo | URL) =>
		Promise.resolve(
			String(input).includes("chair.png")
				? new Response(new Uint8Array([1, 2, 3]), { headers: { "content-type": "image/png" } })
				: page(),
		),
	);
	vi.stubGlobal("fetch", ask);
	return ask;
};
const html = () => new Response(PAGE, { headers: { "content-type": "text/html; charset=utf-8" } });

it("knows what a link leads to", () => {
	expect(typeOfLink("https://a.com/loop.GIF?x=1")).toBe("clip");
	expect(typeOfLink("https://a.com/shot.png")).toBe("picture");
	expect(typeOfLink("https://youtu.be/dQw4w9WgXcQ?si=abc")).toBe("video");
	expect(typeOfLink("https://github.com/a/b/blob/main/x/SKILL.md")).toBe("skill");
	expect(typeOfLink("https://a.com/")).toBe("link");
});

it("sees the same page behind different shared links", () => {
	expect(cleanLink("https://youtu.be/dQw4w9WgXcQ?si=abc")).toBe(
		"https://www.youtube.com/watch?v=dQw4w9WgXcQ",
	);
	expect(cleanLink("https://a.com/x?id=4&utm_source=mail#part")).toBe("https://a.com/x?id=4#part");
	expect(cleanLink("https://a.com/x?q=a%20b")).toBe("https://a.com/x?q=a%20b");
});

it("reads a page's name and picture", async () => {
	expect(await readHead(html(), "https://a.com/shop/")).toEqual({
		title: "Chairs – that's all",
		image: "https://a.com/chair.png?a=1&b=2",
	});
	const bare = new Response("<title>Plain &amp; simple</title><body><svg><title>No</title></svg>");
	expect(await readHead(bare, "https://a.com/")).toEqual({ title: "Plain & simple" });
});

it("fills in a saved link and keeps its picture", async () => {
	web(html);
	const saved = await make({ body: "So sure of itself", meta: { url: "https://a.com/fills" } });
	const now = await read(saved.id);
	expect(now).toMatchObject({
		title: "Chairs – that's all",
		body: "So sure of itself",
		meta: { type: "link", url: "https://a.com/fills" },
		files: [{ mime: "image/png" }],
	});
	expect((await call(`/files/${now.files[0].id}`)).headers.get("content-type")).toBe("image/png");
});

it("doesn't keep asking a page that won't answer", async () => {
	const ask = web(() => new Response("no", { status: 403 }));
	const saved = await make({ meta: { url: "https://a.com/shut" } });
	await read(saved.id);
	expect(await read(saved.id)).toMatchObject({ title: "", files: [] });
	expect(ask).toHaveBeenCalledTimes(1);
});

it("keeps one find for the same link, and everything you wrote about it", async () => {
	web(html);
	const first = await make({ body: "The spacing", meta: { url: "https://a.com/twice" } });
	const again = { body: "The type too", meta: { url: "https://a.com/twice?utm_source=x" } };
	expect((await make(again)).id).toBe(first.id);
	// A retry after a dropped connection.
	expect((await make(again)).body).toBe("The spacing\nThe type too");
	const all = await list("/entries?kind=find");
	expect(all.filter((e) => e.meta.url === "https://a.com/twice")).toHaveLength(1);
});

it("keeps finds and notes on their own sides", async () => {
	const find = await make({ title: "zebra poster", extra: "words", meta: { type: "skill" } });
	const note = await (
		await call("/entries", "POST", { kind: "note", title: "zebra page" })
	).json<Saved>();
	const has = async (path: string) => (await list(path)).map((e) => e.id);
	expect(await has("/entries")).toContain(note.id);
	expect(await has("/entries")).not.toContain(find.id);
	expect(await has("/entries?kind=find")).toContain(find.id);
	expect(await has("/search?q=zebra")).toEqual(expect.arrayContaining([find.id, note.id]));
	expect(await has("/search?q=zebra&kind=find")).toEqual([find.id]);
	expect(await has(`/entries/${find.id}/related`)).not.toContain(note.id);
	expect(await has(`/entries/${note.id}/related`)).not.toContain(find.id);
});
