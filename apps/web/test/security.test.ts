import { applyD1Migrations, createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { beforeAll, beforeEach, expect, inject, it } from "vite-plus/test";
import { forgetOld, lockOf, network } from "../server/auth.ts";
import worker from "../server/index.ts";
import type { Bindings } from "../server/types.ts";

const RIGHT = "correct horse battery";
const SITE = "https://notes.example.com";
const HOUR = 60 * 60_000;

beforeAll(() => applyD1Migrations(env.DB, inject("migrations")));
beforeEach(() =>
	env.DB.batch(
		["sessions", "login_attempts", "usage", "passkeys"].map((t) =>
			env.DB.prepare(`DELETE FROM ${t}`),
		),
	),
);

type Options = {
	headers?: Record<string, string>;
	body?: BodyInit | null;
	passcode?: string;
	bindings?: Partial<Bindings>;
};
async function call(method: string, path: string, options: Options = {}) {
	const ctx = createExecutionContext();
	const request = new Request(`${SITE}/api${path}`, {
		method,
		headers: options.headers ?? {},
		body: options.body ?? null,
	});
	const response = await worker.fetch(
		request,
		{
			DB: env.DB,
			FILES: env.FILES,
			APP_PASSCODE: options.passcode ?? RIGHT,
			...options.bindings,
		},
		ctx,
	);
	await waitOnExecutionContext(ctx);
	return response;
}
const guess = async (ip: string, passcode: string, set = RIGHT) =>
	await call("POST", "/login", {
		headers: { "cf-connecting-ip": ip },
		body: JSON.stringify({ passcode }),
		passcode: set,
	});
const signIn = async (ip = "9.9.9.9", set = RIGHT) => {
	const response = await guess(ip, set, set);
	expect(response.status).toBe(200);
	return response.headers.get("set-cookie")!.split(";")[0];
};
const opens = async (cookie: string, passcode = RIGHT) =>
	(await call("GET", "/entries", { headers: { cookie }, passcode })).status;
const count = (list: number[], status: number) => list.filter((s) => s === status).length;
const later = async (ms: number) =>
	await env.DB.prepare("UPDATE login_attempts SET at = at - ?").bind(ms).run();

it("refuses every private route to a stranger", async () => {
	const id = crypto.randomUUID();
	const routes = `GET /session,GET /topics,POST /topics,GET /entries,POST /entries,GET /entries/${id},PATCH /entries/${id},DELETE /entries/${id},PUT /entries/${id}/files/media,GET /entries/${id}/related,POST /entries/${id}/merge,POST /entries/${id}/unmerge,GET /files/${id},GET /trash,POST /trash/${id}/restore,DELETE /trash/${id},POST /links,DELETE /links/a/b,GET /search,POST /ask,GET /books,GET /books/OL1W/chapters,GET /youtube/aaaaaaaaaaa,GET /passkeys,POST /passkeys/options,POST /passkeys,DELETE /passkeys/x,POST /logout/everywhere`;
	for (const route of routes.split(",")) {
		const [method, path] = route.split(" ") as [string, string];
		expect([route, (await call(method, path)).status]).toEqual([route, 401]);
		expect(
			(await call(method, path, { headers: { cookie: "margin_session=9999999999999.forged" } }))
				.status,
		).toBe(401);
	}
});

it("allows five wrong passcodes from one network, then makes it wait longer each time", async () => {
	const tries: number[] = [];
	for (let i = 0; i < 12; i++) {
		tries.push((await guess("1.1.1.1", `wrong ${i}`)).status);
	}
	expect([count(tries, 401), count(tries, 429)]).toEqual([5, 7]);
	// Even the right one has to wait, or the limit would tell a guesser when they're right.
	expect((await guess("1.1.1.1", RIGHT)).status).toBe(429);
	expect((await guess("1.1.1.2", RIGHT)).status).toBe(200);

	await later(16 * 60_000);
	expect((await guess("1.1.1.1", "sixth")).status).toBe(401);
	await later(16 * 60_000);
	const wait = await guess("1.1.1.1", "seventh");
	expect(wait.status).toBe(429);
	expect((await wait.json<{ error: string }>()).error).toContain("Wait 14 minutes");
	await later(15 * 60_000);
	expect((await guess("1.1.1.1", RIGHT)).status).toBe(200);
	// Signing in clears the slate.
	expect((await guess("1.1.1.1", "typo")).status).toBe(401);
});

it("counts guesses sent at the same moment", async () => {
	const all = await Promise.all(Array.from({ length: 40 }, (_, i) => guess("2.2.2.2", `w${i}`)));
	expect(
		count(
			all.map((r) => r.status),
			401,
		),
	).toBe(5);
});

it("treats an IPv6 range as one network, and stops everyone after fifty", async () => {
	const range: number[] = [];
	for (let i = 0; i < 20; i++) {
		range.push((await guess(`2001:db8:1:1${i.toString(16).padStart(2, "0")}::5`, `v${i}`)).status);
	}
	expect(count(range, 401)).toBe(5);
	expect(network("2001:db8::1")).toBe(network("2001:db8:0:00ff::"));
	expect(network("2001:db8:0:100::1")).not.toBe(network("2001:db8::1"));
	expect(network("::ffff:1.2.3.4")).toBe(network("1.2.3.4"));

	const many = await Promise.all(
		Array.from({ length: 80 }, (_, i) => guess(`10.0.${i}.1`, `m${i}`)),
	);
	expect(
		count(
			many.map((r) => r.status),
			401,
		),
	).toBe(45);
	expect((await guess("8.8.8.8", RIGHT)).status).toBe(429);
	await later(25 * HOUR);
	expect((await guess("8.8.8.8", RIGHT)).status).toBe(200);
});

it("doesn't lock you out when an app keeps sending your old passcode", async () => {
	const old: number[] = [];
	for (let i = 0; i < 30; i++) {
		old.push((await guess("3.3.3.3", "last year's passcode")).status);
	}
	expect(count(old, 401)).toBe(30);
	expect((await guess("3.3.3.3", RIGHT)).status).toBe(200);
});

it("really ends a sign-in, here or everywhere", async () => {
	const [phone, laptop, stolen] = [await signIn(), await signIn(), await signIn()];
	await call("POST", "/logout", { headers: { cookie: stolen } });
	expect([await opens(stolen), await opens(phone), await opens(laptop)]).toEqual([401, 200, 200]);
	await call("POST", "/logout/everywhere", { headers: { cookie: phone } });
	expect([await opens(phone), await opens(laptop)]).toEqual([401, 401]);
	const kept = await env.DB.prepare("SELECT count(*) AS n FROM sessions").first<{ n: number }>();
	expect(kept?.n).toBe(0);
});

it("never stores the cookie itself, and forgets sign-ins after 90 days", async () => {
	const cookie = await signIn();
	const row = await env.DB.prepare("SELECT id FROM sessions").first<{ id: string }>();
	expect(cookie).not.toContain(row!.id);
	await forgetOld({ DB: env.DB, FILES: env.FILES }, Date.now() + 91 * 24 * HOUR);
	expect(await opens(cookie)).toBe(401);
});

it("signs out every device and drops every Face ID when the passcode changes", async () => {
	const before = await signIn();
	const add = async (id: string, lock: string | null) =>
		await env.DB.prepare(
			"INSERT INTO passkeys (id, public_key, counter, name, created_at, lock) VALUES (?, x'00', 0, 'Mac', 0, ?)",
		)
			.bind(id, lock)
			.run();
	await add("mine", await lockOf({ DB: env.DB, FILES: env.FILES, APP_PASSCODE: RIGHT }));
	await add("from before this existed", null);
	const listed = async (cookie: string, passcode: string) =>
		await (await call("GET", "/passkeys", { headers: { cookie }, passcode })).json<object[]>();
	expect(await listed(before, RIGHT)).toHaveLength(1);

	const next = "a brand new passcode";
	expect(await opens(before, next)).toBe(401);
	const locked = await (
		await call("GET", "/entries", { passcode: next })
	).json<{ passkeys: boolean }>();
	expect(locked.passkeys).toBe(false);
	expect(await listed(await signIn("9.9.9.9", next), next)).toEqual([]);
	expect(await opens(before, RIGHT)).toBe(401);
});

it("only takes changes from its own pages", async () => {
	const cookie = await signIn();
	const post = async (headers: Record<string, string>) =>
		(
			await call("POST", "/entries", {
				headers: { cookie, ...headers },
				body: JSON.stringify({ kind: "note", title: "x" }),
			})
		).status;
	expect(await post({ origin: "https://blog.example.com", "content-type": "text/plain" })).toBe(
		403,
	);
	expect(await post({ origin: "null" })).toBe(403);
	expect(await post({ "sec-fetch-site": "same-site" })).toBe(403);
	expect(await post({ "sec-fetch-site": "cross-site" })).toBe(403);
	expect(await post({ origin: SITE, "sec-fetch-site": "same-origin" })).toBe(201);
	// The Mac and iPhone apps send neither.
	expect(await post({})).toBe(201);
});

it("keeps daily limits, even for many requests at once", async () => {
	const cookie = await signIn();
	const headers = { cookie };
	const used = async (what: string, n: number) =>
		await env.DB.prepare("INSERT OR REPLACE INTO usage (day, what, n) VALUES (?, ?, ?)")
			.bind(new Date().toISOString().slice(0, 10), what, n)
			.run();
	const note = await (
		await call("POST", "/entries", { headers, body: JSON.stringify({ kind: "snippet" }) })
	).json<{ id: string }>();
	const upload = async () =>
		await call("PUT", `/entries/${note.id}/files/media`, {
			headers: { ...headers, "content-type": "image/png", "content-length": "4" },
			body: "abcd",
		});
	expect((await upload()).status).toBe(201);
	await used("uploads", 5 * 1024 ** 3 - 3);
	const refused = await upload();
	expect(refused.status).toBe(429);
	expect((await refused.json<{ code: string }>()).code).toBe("limit");

	const gone = await Promise.all(
		Array.from({ length: 60 }, () => call("DELETE", "/trash/nothing", { headers })),
	);
	expect(
		count(
			gone.map((r) => r.status),
			200,
		),
	).toBe(50);

	let asked = 0;
	// oxlint-disable-next-line quality/no-chained-type-assertions -- only run() is ever called
	const AI = {
		run: async () => {
			asked++;
			return { response: "read" };
		},
	} as unknown as Ai;
	await used("questions", 200);
	const ask = await call("POST", "/ask", {
		headers,
		body: JSON.stringify({ question: "anything?" }),
		bindings: { AI },
	});
	expect([ask.status, asked]).toEqual([429, 0]);

	// Past the picture limit a picture is still saved, only not read.
	await used("uploads", 0);
	await used("pictures", 300);
	const saved = await call("PUT", `/entries/${note.id}/files/media`, {
		headers: { ...headers, "content-type": "image/png", "content-length": "4" },
		body: "abcd",
		bindings: { AI },
	});
	expect([saved.status, asked]).toEqual([201, 0]);
});

it("won't read something huge from a stranger", async () => {
	const big = JSON.stringify({ passcode: "x".repeat(100_000) });
	const headers = { "content-length": String(big.length) };
	expect((await call("POST", "/login", { headers, body: big })).status).toBe(413);
});
