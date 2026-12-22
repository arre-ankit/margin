import { applyD1Migrations, createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, beforeAll, expect, inject, it, vi } from "vite-plus/test";
import { againAt, isDue } from "../client/problems.ts";
import worker from "../server/index.ts";
import { exampleIn, slugIn } from "../server/problems.ts";

beforeAll(() => applyD1Migrations(env.DB, inject("migrations")));
afterEach(() => vi.unstubAllGlobals());

const content = `<p>Given an array.</p><p><strong class="example">Example 1:</strong></p>
<pre>
<strong>Input:</strong> grid = [&quot;1&quot;], n = 10<sup>2</sup>
<strong>Output:</strong> 1
<strong>Explanation:</strong> The answer is a secret.
</pre><p><strong>Example 2:</strong></p>`;
const reply = () =>
	Response.json({
		data: {
			question: {
				questionFrontendId: "146",
				title: "LRU Cache",
				difficulty: "Medium",
				topicTags: [{ name: "Hash Table" }, { name: "Design" }],
				content,
			},
		},
	});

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
type Saved = { id: string; title: string; meta: object; tries?: Array<[number, string]> };
const make = async (body: object) => (await call("/entries", "POST", body)).json<Saved>();
const read = async (id: string) =>
	(await (await call(`/entries/${id}`)).json<{ entry: Saved }>()).entry;

it("knows a problem's address", () => {
	expect(slugIn("https://leetcode.com/problems/two-sum/description/?a=1")).toBe("two-sum");
	expect(slugIn("https://leetcode.com/contest/weekly-1/problems/Two-Sum/")).toBe("two-sum");
	expect(slugIn("https://leetcode.com/problemset/")).toBeUndefined();
});

it("takes the first example without its explanation", () => {
	expect(exampleIn(content)).toBe('Input: grid = ["1"], n = 10^2\nOutput: 1');
	expect(exampleIn("<p>Nothing here</p>")).toBe("");
});

it("fills in a saved problem without touching what was typed", async () => {
	vi.stubGlobal("fetch", () => Promise.resolve(reply()));
	// Saved by an older version, which only kept the address and a guessed name.
	const old = await make({
		kind: "problem",
		title: "Lru Cache",
		meta: { url: "https://leetcode.com/problems/lru-cache/" },
	});
	expect(await read(old.id)).toMatchObject({
		title: "LRU Cache",
		meta: {
			leetcode: "lru-cache",
			number: "146",
			difficulty: "Medium",
			patterns: ["Hash Table", "Design"],
		},
	});
	const named = await make({
		kind: "problem",
		title: "My name",
		meta: { leetcode: "lru-cache", trick: "Map plus a linked list" },
	});
	expect(await read(named.id)).toMatchObject({
		title: "My name",
		meta: { trick: "Map plus a linked list", difficulty: "Medium" },
	});
});

it("doesn't keep asking when LeetCode won't answer, and leaves typed names alone", async () => {
	const ask = vi.fn(() => Promise.resolve(new Response("no", { status: 403 })));
	vi.stubGlobal("fetch", ask);
	const saved = await make({ kind: "problem", title: "", meta: { leetcode: "two-sum" } });
	await read(saved.id);
	await read(saved.id);
	const typed = await make({ kind: "problem", title: "From an interview" });
	await read(typed.id);
	expect(ask).toHaveBeenCalledTimes(1);
});

it("lists a problem with how each try went", async () => {
	const p = await make({ kind: "problem", title: "Typed" });
	await make({ kind: "snippet", parent_id: p.id, meta: { type: "text", stage: "first" } });
	await make({
		kind: "snippet",
		parent_id: p.id,
		meta: { type: "text", stage: "first", result: "saw" },
	});
	const all = await (await call("/entries?kind=problem")).json<Saved[]>();
	expect(all.find((e) => e.id === p.id)?.tries).toEqual([[expect.any(Number), "saw"]]);
	const note = await make({ kind: "note", title: "A page" });
	expect(await read(note.id)).not.toHaveProperty("tries");
});

it("brings a problem back later each time you solve it alone", () => {
	const on = (month: number, day: number, hour = 9) =>
		new Date(2027, month - 1, day, hour).getTime();
	const day = (...tries: Array<[number, string]>) => {
		const at = againAt(tries);
		return at === null ? null : [at.getMonth() + 1, at.getDate()];
	};
	expect(day()).toBeNull();
	expect(day([on(1, 1), "saw"])).toEqual([1, 2]);
	expect(day([on(1, 1), "hint"])).toEqual([1, 3]);
	expect(day([on(1, 1), "alone"])).toEqual([1, 4]);
	expect(day([on(1, 1), "alone"], [on(1, 4), "alone"])).toEqual([1, 11]);
	expect(day([on(1, 1), "alone"], [on(1, 4), "alone"], [on(1, 11), "alone"])).toEqual([2, 10]);
	// Twice in one day is one step, and needing help starts over.
	expect(day([on(1, 1), "alone"], [on(1, 1, 20), "alone"])).toEqual([1, 4]);
	expect(day([on(1, 1), "alone"], [on(1, 4), "saw"], [on(1, 5), "alone"])).toEqual([1, 8]);
	// The order they arrive in doesn't matter, and it's due from the morning of that day.
	expect(day([on(1, 4), "alone"], [on(1, 1), "alone"])).toEqual([1, 11]);
	expect(isDue([[on(1, 1, 22), "saw"]], new Date(2027, 0, 1, 23))).toBe(false);
	expect(isDue([[on(1, 1, 22), "saw"]], new Date(2027, 0, 2, 7))).toBe(true);
});
