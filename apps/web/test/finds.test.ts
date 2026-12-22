import { applyD1Migrations, createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, beforeAll, expect, inject, it, vi } from "vite-plus/test";
import { cleanLink, installOf, linkOfCommand, typeOfLink } from "../client/finds.ts";
import { readHead, sortByWords } from "../server/finds.ts";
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

it("knows where a link belongs when its address says so", () => {
	const known: Record<string, string | undefined> = {
		"https://a.com/loop.GIF?x=1": "inspiration",
		"https://a.com/shot.png": "inspiration",
		"https://www.awwwards.com/": "inspiration",
		"https://youtu.be/dQw4w9WgXcQ?si=abc": "watch",
		"https://ui.shadcn.com/docs": "component",
		"https://www.npmjs.com/package/x": "tool",
		"https://github.com/a/b/blob/main/x/SKILL.md": "skill",
		"https://github.com/anthropics/skills": "skill",
		"https://github.com/a/claude-skills/tree/main": "skill",
		"https://github.com/a/skillshare": undefined,
		"https://notvimeo.com/1": undefined,
		"https://a.com/": undefined,
	};
	for (const [url, type] of Object.entries(known)) {
		expect(typeOfLink(url), url).toBe(type);
	}
});

it("treats a skill's page and its install command as the same thing", () => {
	const command = "npx skills add https://github.com/anthropics/skills --skill frontend-design";
	const page = "https://skills.sh/anthropics/skills/frontend-design";
	expect(installOf(page)).toBe(command);
	expect(
		installOf("https://github.com/anthropics/skills/blob/main/skills/frontend-design/SKILL.md"),
	).toBe(command);
	expect(installOf("https://a.com/x/y")).toBeUndefined();
	expect(installOf("https://github.com/a/b;rm")).toBe("npx skills add https://github.com/a/b");
	expect(linkOfCommand(`$ ${command}`)).toBe(page);
	expect(linkOfCommand("npx skills add a/b@c -g -y")).toBe("https://skills.sh/a/b/c");
	expect(linkOfCommand("npx skills add a/b")).toBe("https://github.com/a/b");
	expect(linkOfCommand("npx create-app a/b")).toBeUndefined();
});

it("sorts a page by what it says about itself", () => {
	const sort = (title: string, about = "", url = "https://a.com/", kind = "website") =>
		sortByWords(url, { title, about, kind });
	expect(sort("Magic", "Beautiful UI components and templates for your landing page.")).toBe(
		"component",
	);
	expect(sort("Bun", "A fast JavaScript runtime and toolkit.")).toBe("tool");
	expect(sort("a/b", "", "https://github.com/a/b")).toBe("tool");
	expect(sort("Public repository for Agent Skills")).toBe("skill");
	expect(sort("An Interactive Guide to CSS Transitions")).toBe("watch");
	expect(sort("10 React components to try", "", "https://a.com/post", "article")).toBe("watch");
	expect(sort("Jane Doe, portfolio")).toBe("inspiration");
	expect(sort("Chairs that fold flat")).toBe("random");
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
		about: "",
		kind: "",
		image: "https://a.com/chair.png?a=1&b=2",
	});
	const bare = new Response("<title>Plain &amp; simple</title><body><svg><title>No</title></svg>");
	expect(await readHead(bare, "https://a.com/")).toMatchObject({ title: "Plain & simple" });
});

it("fills in a saved link and keeps its picture", async () => {
	web(html);
	const saved = await make({ body: "So sure of itself", meta: { url: "https://a.com/fills" } });
	const now = await read(saved.id);
	expect(now).toMatchObject({
		title: "Chairs – that's all",
		body: "So sure of itself",
		meta: { type: "random", url: "https://a.com/fills" },
		files: [{ mime: "image/png" }],
	});
	expect((await call(`/files/${now.files[0].id}`)).headers.get("content-type")).toBe("image/png");
});

it("picks a tab once it has read the page, unless you picked one", async () => {
	const page = `<title>Blocks</title><meta name="description" content="Animated React components.">`;
	web(() => new Response(page, { headers: { "content-type": "text/html" } }));
	const saved = await make({ meta: { url: "https://a.com/blocks" } });
	const sorted = await call(`/entries/${saved.id}`).then((r) =>
		r.json<{ entry: Saved & { extra: string } }>(),
	);
	expect(sorted.entry.meta.type).toBe("component");
	expect(sorted.entry.meta).not.toHaveProperty("auto");
	expect(sorted.entry.extra).toBe("Animated React components.");
	const mine = await make({ meta: { url: "https://a.com/mine", type: "tool" } });
	expect((await read(mine.id)).meta.type).toBe("tool");
	await call(`/entries/${saved.id}`, "PATCH", { meta: { type: "random" } });
	expect((await read(saved.id)).meta.type).toBe("random");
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
