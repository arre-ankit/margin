import { applyD1Migrations, createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, beforeAll, expect, inject, it, vi } from "vite-plus/test";
import worker from "../server/index.ts";
import { chaptersIn, readPage } from "../server/videos.ts";

beforeAll(() => applyD1Migrations(env.DB, inject("migrations")));
afterEach(() => vi.unstubAllGlobals());

const ID = "aircAruvnKk";
const page = `<script>{"title":"Not this one","videoDetails":{"videoId":"${ID}","title":"The \\"best\\" talk","lengthSeconds":"600","shortDescription":"Links\\n0:00 Intro\\n1:05 - Why\\n5:00 The end\\n59:00 Too late","author":"A channel"},"publishDate":"2017-10-05T08:11:25-07:00"}</script>`;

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
type Meta = { youtube?: string; author?: string; length?: number; watch?: string };
type Saved = { id: string; title: string; meta: Meta };
const read = async (id: string) =>
	(await (await call(`/entries/${id}`)).json<{ entry: Saved }>()).entry;

it("reads the ways people write chapters, and ignores other times", () => {
	expect(chaptersIn("(0:00) Hello\n▶ 01:30 – 02:10 | Setup\nDeep dive - 1:02:03")).toEqual([
		{ t: 0, title: "Hello" },
		{ t: 90, title: "Setup" },
		{ t: 3723, title: "Deep dive" },
	]);
	expect(chaptersIn("Live at 10:30 Monday\n11:00 Tuesday\n12:00 Friday")).toEqual([]);
	expect(chaptersIn("0:00 Start\n1:00 End")).toEqual([]);
});

it("reads a video's page", () => {
	expect(readPage(page)).toEqual({
		title: 'The "best" talk',
		author: "A channel",
		length: 600,
		published: "2017-10-05",
		chapters: [
			{ t: 0, title: "Intro" },
			{ t: 65, title: "Why" },
			{ t: 300, title: "The end" },
		],
	});
	expect(readPage("<html>Before you continue</html>")).toBeNull();
});

it("fills in a saved video without touching what was typed", async () => {
	vi.stubGlobal("fetch", () => Promise.resolve(new Response(page)));
	const bare = await (
		await call("/entries", "POST", { kind: "video", title: "", meta: { youtube: ID } })
	).json<Saved>();
	expect(await read(bare.id)).toMatchObject({
		title: 'The "best" talk',
		meta: { author: "A channel", length: 600, published: "2017-10-05" },
	});
	const named = await (
		await call("/entries", "POST", {
			kind: "video",
			title: "My name for it",
			meta: { youtube: ID, author: "Me", watch: "done" },
		})
	).json<Saved>();
	expect(await read(named.id)).toMatchObject({
		title: "My name for it",
		meta: { author: "Me", watch: "done", length: 600 },
	});
});

it("doesn't keep asking when YouTube won't answer", async () => {
	const ask = vi.fn(() => Promise.resolve(new Response("no", { status: 500 })));
	vi.stubGlobal("fetch", ask);
	const saved = await (
		await call("/entries", "POST", { kind: "video", title: "", meta: { youtube: ID } })
	).json<Saved>();
	const asked = ask.mock.calls.length;
	await read(saved.id);
	await read(saved.id);
	expect(ask.mock.calls.length).toBe(asked);
});
