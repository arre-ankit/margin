import {
	generateAuthenticationOptions,
	generateRegistrationOptions,
	verifyAuthenticationResponse,
	verifyRegistrationResponse,
} from "@simplewebauthn/server";
import type { AuthenticationResponseJSON, RegistrationResponseJSON } from "@simplewebauthn/server";
import type { Context } from "hono";
import { deleteCookie, getSignedCookie, setSignedCookie } from "hono/cookie";
import { lockOf, startSession } from "./auth.ts";
import type { Bindings } from "./types.ts";

type C = Context<{ Bindings: Bindings }>;
type Purpose = "add" | "open";
type PasskeyRow = { id: string; public_key: number[]; counter: number; transports: string };

const COOKIE = "margin_challenge";
const FIVE_MINUTES = 5 * 60;
// Passkeys belong to one person, so there is only ever one user.
const OWNER = new TextEncoder().encode("margin-owner");

const site = (c: C) => {
	const { origin, hostname } = new URL(c.req.url);
	return { origin, hostname };
};

async function signingKey(env: Bindings): Promise<string> {
	const row = await env.DB.prepare(
		"SELECT value FROM signing_keys WHERE name = 'challenge'",
	).first<{ value: string }>();
	if (!row) {
		throw new Error("The challenge signing key is missing. Apply the database migrations.");
	}
	return row.value;
}

async function rememberChallenge(c: C, purpose: Purpose, challenge: string): Promise<void> {
	const expires = Date.now() + FIVE_MINUTES * 1000;
	await setSignedCookie(c, COOKIE, `${purpose}.${expires}.${challenge}`, await signingKey(c.env), {
		httpOnly: true,
		secure: !import.meta.env.DEV,
		sameSite: "Strict",
		path: "/api/passkeys",
		maxAge: FIVE_MINUTES,
	});
}

async function recallChallenge(c: C, purpose: Purpose): Promise<string | null> {
	const value = await getSignedCookie(c, await signingKey(c.env), COOKIE);
	deleteCookie(c, COOKIE, { path: "/api/passkeys" });
	const [madeFor, expires, challenge] = (value || "").split(".");
	return madeFor === purpose && challenge && Number(expires) > Date.now() ? challenge : null;
}

/** True the first time only, so a captured reply can't be sent again. */
async function spend(env: Bindings, challenge: string): Promise<boolean> {
	const now = Date.now();
	const [, inserted] = await env.DB.batch([
		env.DB.prepare("DELETE FROM used_challenges WHERE expires_at < ?").bind(now),
		env.DB.prepare(
			"INSERT OR IGNORE INTO used_challenges (challenge, expires_at) VALUES (?, ?)",
		).bind(challenge, now + FIVE_MINUTES * 1000),
	]);
	return inserted.meta.changes === 1;
}

export async function listPasskeys(c: C): Promise<Response> {
	const { results } = await c.env.DB.prepare(
		"SELECT id, name, created_at, used_at FROM passkeys WHERE lock = ? ORDER BY created_at",
	)
		.bind(await lockOf(c.env))
		.all();
	return c.json(results);
}

export async function addOptions(c: C): Promise<Response> {
	const { results } = await c.env.DB.prepare("SELECT id FROM passkeys WHERE lock = ?")
		.bind(await lockOf(c.env))
		.all<{ id: string }>();
	const options = await generateRegistrationOptions({
		rpName: "Margin",
		rpID: site(c).hostname,
		userName: "Margin",
		userID: OWNER,
		excludeCredentials: results,
		authenticatorSelection: { residentKey: "required", userVerification: "required" },
	});
	await rememberChallenge(c, "add", options.challenge);
	return c.json(options);
}

export async function addPasskey(c: C): Promise<Response> {
	const expectedChallenge = await recallChallenge(c, "add");
	const input = await c.req.json<{ response: RegistrationResponseJSON; name?: unknown }>();
	const { origin, hostname } = site(c);
	const result =
		expectedChallenge &&
		(await verifyRegistrationResponse({
			response: input.response,
			expectedChallenge,
			expectedOrigin: origin,
			expectedRPID: hostname,
			requireUserVerification: true,
		}).catch((error: unknown) => {
			console.warn("passkey rejected", error);
			return null;
		}));
	if (
		!expectedChallenge ||
		!result ||
		!result.verified ||
		!(await spend(c.env, expectedChallenge))
	) {
		return c.json({ error: "Face ID wasn't set up. Try again." }, 400);
	}
	const { credential } = result.registrationInfo;
	const name = typeof input.name === "string" && input.name.trim() ? input.name.trim() : "Device";
	await c.env.DB.prepare(
		"INSERT INTO passkeys (id, public_key, counter, transports, name, created_at, lock) VALUES (?, ?, ?, ?, ?, ?, ?)",
	)
		.bind(
			credential.id,
			credential.publicKey,
			credential.counter,
			JSON.stringify(credential.transports ?? []),
			name.slice(0, 60),
			Date.now(),
			await lockOf(c.env),
		)
		.run();
	return c.json({ ok: true }, 201);
}

/** Sessions opened with this passkey stop working too: requireSession looks the passkey up. */
export async function removePasskey(c: C): Promise<Response> {
	await c.env.DB.prepare("DELETE FROM passkeys WHERE id = ?").bind(c.req.param("id")).run();
	return c.json({ ok: true });
}

export async function openOptions(c: C): Promise<Response> {
	if (!c.env.APP_PASSCODE) {
		return c.json({ error: "Face ID isn't in use here." }, 400);
	}
	const options = await generateAuthenticationOptions({
		rpID: site(c).hostname,
		userVerification: "required",
	});
	await rememberChallenge(c, "open", options.challenge);
	return c.json(options);
}

export async function openWithPasskey(c: C): Promise<Response> {
	const refuse = () =>
		c.json({ error: "That didn't match a device you've set up. Use your passcode." }, 401);
	if (!c.env.APP_PASSCODE) {
		return refuse();
	}
	const expectedChallenge = await recallChallenge(c, "open");
	const response = await c.req.json<AuthenticationResponseJSON>();
	if (!expectedChallenge || typeof response.id !== "string") {
		return refuse();
	}
	const row = await c.env.DB.prepare(
		"SELECT id, public_key, counter, transports FROM passkeys WHERE id = ? AND lock = ?",
	)
		.bind(response.id, await lockOf(c.env))
		.first<PasskeyRow>();
	if (!row) {
		return refuse();
	}
	const { origin, hostname } = site(c);
	const result = await verifyAuthenticationResponse({
		response,
		expectedChallenge,
		expectedOrigin: origin,
		expectedRPID: hostname,
		requireUserVerification: true,
		credential: {
			id: row.id,
			publicKey: new Uint8Array(row.public_key),
			counter: row.counter,
			transports: JSON.parse(row.transports) as string[],
		},
	}).catch((error: unknown) => {
		console.warn("passkey refused", error);
		return null;
	});
	if (!result?.verified || !(await spend(c.env, expectedChallenge))) {
		return refuse();
	}
	await c.env.DB.prepare("UPDATE passkeys SET counter = ?, used_at = ? WHERE id = ?")
		.bind(result.authenticationInfo.newCounter, Date.now(), row.id)
		.run();
	await startSession(c, row.id);
	return c.json({ ok: true });
}
