import type { Context, Next } from "hono";
import { deleteCookie, getSignedCookie, setSignedCookie } from "hono/cookie";
import type { Bindings } from "./types.ts";

type C = Context<{ Bindings: Bindings }>;
const COOKIE = "margin_session";
const NINETY_DAYS = 60 * 60 * 24 * 90;
const WINDOW = 15 * 60_000;
const MAX_FAILURES = 8;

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

async function same(a: string, b: string): Promise<boolean> {
	const enc = new TextEncoder();
	const [x, y] = await Promise.all([
		crypto.subtle.digest("SHA-256", enc.encode(a)),
		crypto.subtle.digest("SHA-256", enc.encode(b)),
	]);
	return crypto.subtle.timingSafeEqual(x, y);
}

/** Whether this passkey, or any passkey at all, is still set up. */
async function passkeyExists(env: Bindings, id?: string): Promise<boolean> {
	const query = id
		? env.DB.prepare("SELECT 1 FROM passkeys WHERE id = ?").bind(id)
		: env.DB.prepare("SELECT 1 FROM passkeys LIMIT 1");
	return (await query.first()) !== null;
}

/** Remembers which passkey opened the session, so removing that device also signs it out. */
export async function startSession(c: C, passkey?: string): Promise<void> {
	const expires = String(Date.now() + NINETY_DAYS * 1000);
	await setSignedCookie(
		c,
		COOKIE,
		passkey ? `${expires}.${passkey}` : expires,
		c.env.APP_PASSCODE!,
		{
			httpOnly: true,
			secure: !import.meta.env.DEV,
			sameSite: "Lax",
			path: "/",
			maxAge: NINETY_DAYS,
		},
	);
}

export async function requireSession(c: C, next: Next): Promise<Response | void> {
	const state = gate(c);
	if (state === "open") {
		return next();
	}
	if (state === "unset") {
		return c.json({ error: "Set the APP_PASSCODE secret to open this app.", code: "unset" }, 503);
	}
	const value = await getSignedCookie(c, c.env.APP_PASSCODE!, COOKIE);
	const [expires, passkey] = (value || "0").split(".");
	if (Number(expires) > Date.now() && (!passkey || (await passkeyExists(c.env, passkey)))) {
		return next();
	}
	const passkeys = await passkeyExists(c.env);
	return c.json({ error: "Enter your passcode.", code: "locked", passkeys }, 401);
}

export async function login(c: C): Promise<Response> {
	const expected = c.env.APP_PASSCODE;
	if (!expected) {
		return c.json({ error: "No passcode is set." }, 400);
	}
	const ip = c.req.header("cf-connecting-ip") ?? "local";
	const since = Date.now() - WINDOW;
	const failures = await c.env.DB.prepare(
		"SELECT count(*) AS n FROM login_failures WHERE ip = ? AND at > ?",
	)
		.bind(ip, since)
		.first<{ n: number }>();
	if ((failures?.n ?? 0) >= MAX_FAILURES) {
		return c.json({ error: "Too many tries. Wait 15 minutes." }, 429);
	}
	const { passcode } = await c.req.json<{ passcode?: unknown }>();
	if (typeof passcode !== "string" || !(await same(passcode, expected))) {
		await c.env.DB.batch([
			c.env.DB.prepare("DELETE FROM login_failures WHERE at <= ?").bind(since),
			c.env.DB.prepare("INSERT INTO login_failures (ip, at) VALUES (?, ?)").bind(ip, Date.now()),
		]);
		return c.json({ error: "That passcode isn't right." }, 401);
	}
	await startSession(c);
	return c.json({ ok: true });
}

export function logout(c: C): Response {
	deleteCookie(c, COOKIE, { path: "/" });
	return c.json({ ok: true });
}
