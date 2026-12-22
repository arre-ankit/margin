import type { Context, Next } from "hono";
import { deleteCookie, getCookie, setCookie } from "hono/cookie";
import type { Bindings } from "./types.ts";

type C = Context<{ Bindings: Bindings }>;
const COOKIE = "margin_session";
const NINETY_DAYS = 60 * 60 * 24 * 90;
const MINUTE = 60_000;
const DAY = 24 * 60 * MINUTE;
const WAIT = 15 * MINUTE;
/** Wrong passcodes from one network before it has to wait. Each one after that doubles the wait. */
const TRIES = 5;
/** Wrong passcodes a day from everyone together. After that only Face ID opens Margin. */
const TRIES_TOGETHER = 50;

declare global {
	interface ImportMeta {
		readonly env: { readonly DEV: boolean };
	}
}

/** No passcode is fine on your own machine. Once deployed, the app stays shut until one is set. */
function gate(c: C): "open" | "locked" | "unset" {
	if (c.env.APP_PASSCODE) {
		return "locked";
	}
	return import.meta.env.DEV ? "open" : "unset";
}

const bytes = (text: string) => new TextEncoder().encode(text);
const hex = (buffer: ArrayBuffer) =>
	[...new Uint8Array(buffer)].map((b) => b.toString(16).padStart(2, "0")).join("");

async function same(a: string, b: string): Promise<boolean> {
	const [x, y] = await Promise.all([
		crypto.subtle.digest("SHA-256", bytes(a)),
		crypto.subtle.digest("SHA-256", bytes(b)),
	]);
	return crypto.subtle.timingSafeEqual(x, y);
}

/** The key never changes, so one read lasts as long as this copy of the server runs. */
let key: CryptoKey | undefined;
async function fingerprint(env: Bindings, text: string): Promise<string> {
	if (!key) {
		const row = await env.DB.prepare(
			"SELECT value FROM signing_keys WHERE name = 'fingerprint'",
		).first<{ value: string }>();
		if (!row) {
			throw new Error("The fingerprint key is missing. Apply the database migrations.");
		}
		key = await crypto.subtle.importKey(
			"raw",
			bytes(row.value),
			{ name: "HMAC", hash: "SHA-256" },
			false,
			["sign"],
		);
	}
	return hex(await crypto.subtle.sign("HMAC", key, bytes(text)));
}

/** Stands for the current passcode. Sign-ins and passkeys made under another one don't count. */
export const lockOf = (env: Bindings): Promise<string> =>
	fingerprint(env, `lock:${env.APP_PASSCODE ?? ""}`);

/** Remembers which passkey opened the session, so removing that device also signs it out. */
export async function startSession(c: C, passkey?: string): Promise<void> {
	const token = hex(crypto.getRandomValues(new Uint8Array(32)).buffer);
	const now = Date.now();
	await c.env.DB.prepare(
		"INSERT INTO sessions (id, lock, passkey, created_at, expires_at) VALUES (?, ?, ?, ?, ?)",
	)
		.bind(
			await fingerprint(c.env, `session:${token}`),
			await lockOf(c.env),
			passkey ?? null,
			now,
			now + NINETY_DAYS * 1000,
		)
		.run();
	setCookie(c, COOKIE, token, {
		httpOnly: true,
		secure: !import.meta.env.DEV,
		sameSite: "Lax",
		path: "/",
		maxAge: NINETY_DAYS,
	});
}

export async function requireSession(c: C, next: Next): Promise<Response | void> {
	const state = gate(c);
	if (state === "open") {
		return next();
	}
	if (state === "unset") {
		return c.json({ error: "Set the APP_PASSCODE secret to open this app.", code: "unset" }, 503);
	}
	const lock = await lockOf(c.env);
	const token = getCookie(c, COOKIE);
	const session =
		token &&
		(await c.env.DB.prepare(
			`SELECT 1 FROM sessions s WHERE s.id = ?1 AND s.lock = ?2 AND s.expires_at > ?3
				AND (s.passkey IS NULL OR EXISTS (SELECT 1 FROM passkeys p WHERE p.id = s.passkey AND p.lock = ?2))`,
		)
			.bind(await fingerprint(c.env, `session:${token}`), lock, Date.now())
			.first());
	if (session) {
		return next();
	}
	const passkeys = await c.env.DB.prepare("SELECT 1 FROM passkeys WHERE lock = ? LIMIT 1")
		.bind(lock)
		.first();
	return c.json(
		{ error: "Enter your passcode.", code: "locked", passkeys: passkeys !== null },
		401,
	);
}

/** One home or office. An IPv6 connection comes with a huge range of addresses, so they count as one. */
export function network(ip: string): string {
	if (!ip.includes(":") || ip.includes(".")) {
		return ip.slice(ip.lastIndexOf(":") + 1);
	}
	const [start = "", end] = ip.toLowerCase().split("::");
	const left = start ? start.split(":") : [];
	const right = end ? end.split(":") : [];
	const middle =
		end === undefined ? [] : Array<string>(Math.max(0, 8 - left.length - right.length)).fill("0");
	const groups = [...left, ...middle, ...right].map((g) => g.padStart(4, "0"));
	return `${groups.slice(0, 3).join(":")}:${groups[3]?.slice(0, 2)}`;
}

/**
 * Takes one try before the passcode is looked at, so many guesses sent at once can't slip past the count.
 * Returns how long to wait instead when there are none left.
 */
async function takeTry(env: Bindings, from: string, guess: string): Promise<number | null> {
	const now = Date.now();
	const since = now - DAY;
	const known = await env.DB.prepare(
		"SELECT 1 FROM login_attempts WHERE network = ? AND guess = ? AND at > ?",
	)
		.bind(from, guess, since)
		.first();
	// An app that keeps sending an old passcode isn't guessing.
	if (known) {
		return null;
	}
	const wait = `${WAIT} * (1 << min(count(*) - ${TRIES}, 6))`;
	const [, taken] = await env.DB.batch([
		env.DB.prepare("DELETE FROM login_attempts WHERE at <= ?").bind(since),
		env.DB.prepare(
			`INSERT OR IGNORE INTO login_attempts (network, guess, at) SELECT ?1, ?2, ?3
				WHERE (SELECT count(*) FROM login_attempts) < ${TRIES_TOGETHER}
				AND NOT EXISTS (SELECT 1 FROM login_attempts WHERE network = ?1
					GROUP BY network HAVING count(*) >= ${TRIES} AND max(at) + ${wait} > ?3)`,
		).bind(from, guess, now),
	]);
	if (taken?.meta.changes === 1) {
		return null;
	}
	const row = await env.DB.prepare(
		`SELECT max(at) + ${wait} AS free FROM login_attempts WHERE network = ? HAVING count(*) >= ${TRIES}`,
	)
		.bind(from)
		.first<{ free: number }>();
	return row && row.free > now ? row.free - now : DAY;
}

const spoken = (ms: number) => {
	const minutes = Math.ceil(ms / MINUTE);
	if (minutes < 60) {
		return minutes === 1 ? "a minute" : `${minutes} minutes`;
	}
	const hours = Math.ceil(minutes / 60);
	return hours === 1 ? "an hour" : `${hours} hours`;
};

export async function login(c: C): Promise<Response> {
	const expected = c.env.APP_PASSCODE;
	if (!expected) {
		return c.json({ error: "No passcode is set." }, 400);
	}
	const { passcode } = await c.req.json<{ passcode?: unknown }>();
	if (typeof passcode !== "string" || !passcode) {
		return c.json({ error: "Enter your passcode." }, 400);
	}
	const from = network(c.req.header("cf-connecting-ip") ?? "local");
	const wait = await takeTry(c.env, from, await fingerprint(c.env, `guess:${passcode}`));
	if (wait !== null) {
		return c.json(
			{
				error: `Too many tries. Wait ${spoken(wait)}, or use Face ID if you set it up.`,
				code: "limit",
			},
			429,
		);
	}
	if (!(await same(passcode, expected))) {
		return c.json({ error: "That passcode isn't right." }, 401);
	}
	const lock = await lockOf(c.env);
	await c.env.DB.batch([
		c.env.DB.prepare("DELETE FROM login_attempts WHERE network = ?").bind(from),
		// Whatever was set up under an earlier passcode.
		c.env.DB.prepare("DELETE FROM sessions WHERE lock != ?").bind(lock),
		c.env.DB.prepare("DELETE FROM passkeys WHERE lock IS NOT ?").bind(lock),
	]);
	await startSession(c);
	return c.json({ ok: true });
}

export async function logout(c: C): Promise<Response> {
	const token = getCookie(c, COOKIE);
	if (token) {
		await c.env.DB.prepare("DELETE FROM sessions WHERE id = ?")
			.bind(await fingerprint(c.env, `session:${token}`))
			.run();
	}
	deleteCookie(c, COOKIE, { path: "/" });
	return c.json({ ok: true });
}

export async function logoutEverywhere(c: C): Promise<Response> {
	await c.env.DB.prepare("DELETE FROM sessions").run();
	deleteCookie(c, COOKIE, { path: "/" });
	return c.json({ ok: true });
}

/** Runs once a day. */
export async function forgetOld(env: Bindings, now = Date.now()): Promise<void> {
	await env.DB.batch([
		env.DB.prepare("DELETE FROM sessions WHERE expires_at <= ?").bind(now),
		env.DB.prepare("DELETE FROM login_attempts WHERE at <= ?").bind(now - DAY),
		env.DB.prepare("DELETE FROM usage WHERE day < ?").bind(
			new Date(now - 7 * DAY).toISOString().slice(0, 10),
		),
	]);
}
