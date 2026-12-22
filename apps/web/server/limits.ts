import type { Context, Next } from "hono";
import type { Bindings } from "./types.ts";

const GB = 1024 ** 3;
/** Far more than one person uses in a day, but a stranger who got in can't run up a bill. */
const DAILY = { uploads: 5 * GB, questions: 200, pictures: 300, destroyed: 50 };

/** Counts towards today's limit and says whether there was room. One statement, so requests can't race past it. */
export async function allowed(
	env: Bindings,
	what: keyof typeof DAILY,
	amount = 1,
): Promise<boolean> {
	if (amount > DAILY[what]) {
		return false;
	}
	const { meta } = await env.DB.prepare(
		`INSERT INTO usage (day, what, n) VALUES (?1, ?2, ?3)
			ON CONFLICT (day, what) DO UPDATE SET n = n + ?3 WHERE n + ?3 <= ?4`,
	)
		.bind(new Date().toISOString().slice(0, 10), what, amount, DAILY[what])
		.run();
	return meta.changes === 1;
}

export const overLimit = (c: Context<{ Bindings: Bindings }>, what: string): Response =>
	c.json({ error: `That's today's limit for ${what}. Try again tomorrow.`, code: "limit" }, 429);

/**
 * Browsers say which site a request comes from. Changes are only taken from Margin's own pages, so another
 * site can't use your sign-in. The Mac and iPhone apps aren't browsers and don't send these headers.
 */
export async function ownSiteOnly(
	c: Context<{ Bindings: Bindings }>,
	next: Next,
): Promise<Response | void> {
	if (c.req.method === "GET" || c.req.method === "HEAD") {
		return next();
	}
	const origin = c.req.header("origin");
	const from = c.req.header("sec-fetch-site");
	if (
		(origin && origin !== new URL(c.req.url).origin) ||
		(from && from !== "same-origin" && from !== "none")
	) {
		return c.json({ error: "Margin only takes changes from its own pages." }, 403);
	}
	return next();
}
