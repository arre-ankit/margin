import { cleanLink, typeOfLink, youtubeId } from "../client/finds.ts";
import { index } from "./ai.ts";
import { allowed } from "./limits.ts";
import type { Bindings } from "./types.ts";
import { findVideo } from "./videos.ts";

/**
 * A saved link gets its name and picture from the page itself, the way it looks when shared in a chat.
 * The picture is copied into Margin, so a find still looks right after the page is gone.
 */
const HOUR = 3_600_000;
const MAX_PAGE = 1_500_000;
const MAX_PICTURE = 12 * 1024 * 1024;
const MAX_CLIP = 60 * 1024 * 1024;

const isLink = (url: unknown): url is string =>
	typeof url === "string" && url.length < 4000 && /^https?:\/\//i.test(url) && URL.canParse(url);

const unescape = (text: string) =>
	text
		.replaceAll(/&#(x?)([\da-f]+);/gi, (all, hex: string, n: string) => {
			const code = Number.parseInt(n, hex ? 16 : 10);
			return code > 0 && code <= 0x10_ff_ff ? String.fromCodePoint(code) : all;
		})
		.replaceAll(/&(quot|apos|lt|gt|nbsp);/g, (_, name: string) => {
			const known: Record<string, string> = { quot: '"', apos: "'", lt: "<", gt: ">", nbsp: " " };
			return known[name];
		})
		.replaceAll("&amp;", "&")
		.replaceAll(/\s+/g, " ")
		.trim();

/** The start of a response. A page's name and picture are always near the top. */
async function start(res: Response, max: number): Promise<Uint8Array<ArrayBuffer>> {
	const parts: Array<Uint8Array> = [];
	let size = 0;
	const reader = (res.body as ReadableStream<Uint8Array> | null)?.getReader();
	while (reader && size < max) {
		const { done, value } = await reader.read();
		if (done) {
			break;
		}
		parts.push(value);
		size += value.length;
	}
	await reader?.cancel();
	const all = new Uint8Array(size);
	let at = 0;
	for (const part of parts) {
		all.set(part, at);
		at += part.length;
	}
	return all;
}

export async function readHead(
	page: Response,
	url: string,
): Promise<{ title: string; image?: string }> {
	const said: Record<string, string> = {};
	let title = "";
	let inBody = false;
	await new HTMLRewriter()
		.on("body", {
			element: () => {
				inBody = true;
			},
		})
		.on("meta", {
			element: (e) => {
				const name = (e.getAttribute("property") ?? e.getAttribute("name") ?? "").toLowerCase();
				said[name] ||= unescape(e.getAttribute("content") ?? "");
			},
		})
		.on("title", {
			text: (t) => {
				// Drawings in a page have titles too.
				title += inBody ? "" : t.text;
			},
		})
		.transform(page)
		.arrayBuffer();
	const image = said["og:image:secure_url"] || said["og:image"] || said["twitter:image"];
	return {
		title: said["og:title"] || said["twitter:title"] || unescape(title),
		...(image && URL.canParse(image, url) && { image: new URL(image, url).href }),
	};
}

async function get(url: string): Promise<Response | null> {
	try {
		const res = await fetch(url, {
			headers: {
				"accept-language": "en",
				"user-agent": "Mozilla/5.0 (compatible; LinkPreview/1.0)",
			},
			signal: AbortSignal.timeout(20_000),
		});
		return res.ok ? res : null;
	} catch {
		return null;
	}
}

const mimeOf = (res: Response) => (res.headers.get("content-type") ?? "").split(";")[0].trim();

/** Keeps a picture or a clip with its find, unless one was added in the meantime. */
async function keep(env: Bindings, id: string, res: Response): Promise<boolean> {
	const mime = mimeOf(res);
	const max = mime.startsWith("video/") ? MAX_CLIP : MAX_PICTURE;
	if (
		!/^(?:image\/(?!svg)|video\/)/.test(mime) ||
		Number(res.headers.get("content-length")) > max
	) {
		await res.body?.cancel();
		return false;
	}
	const bytes = await start(res, max + 1);
	if (!bytes.length || bytes.length > max || !(await allowed(env, "uploads", bytes.length))) {
		return false;
	}
	const file = crypto.randomUUID();
	await env.FILES.put(file, bytes, { httpMetadata: { contentType: mime } });
	const { meta } = await env.DB.prepare(
		`INSERT OR IGNORE INTO files (id, entry_id, role, name, mime, size)
			SELECT ?, id, 'media', 'preview', ?, ? FROM live WHERE id = ?`,
	)
		.bind(file, mime, bytes.length, id)
		.run();
	if (!meta.changes) {
		await env.FILES.delete(file);
	}
	return meta.changes === 1;
}

/** Fills in what a saved link is missing. If the page doesn't answer, opening the find tries again. */
export async function fillFind(env: Bindings, id: string): Promise<void> {
	const row = await env.DB.prepare(
		`SELECT title, meta, (SELECT count(*) FROM files WHERE entry_id = live.id AND role = 'media') AS media
			FROM live WHERE id = ? AND kind = 'find'`,
	)
		.bind(id)
		.first<{ title: string; meta: string; media: number }>();
	const { url, checked = 0 } = JSON.parse(row?.meta ?? "{}") as { url?: unknown; checked?: number };
	const now = Date.now();
	if (!row || !isLink(url) || row.media || checked > now - HOUR) {
		return;
	}
	await env.DB.prepare("UPDATE entries SET meta = json_set(meta, '$.checked', ?) WHERE id = ?")
		.bind(now, id)
		.run();
	let title = "";
	try {
		const youtube = youtubeId(url);
		if (youtube) {
			({ title } = await findVideo(youtube));
			for (const size of ["maxresdefault", "mqdefault"]) {
				const picture = await get(`https://i.ytimg.com/vi/${youtube}/${size}.jpg`);
				if (picture && (await keep(env, id, picture))) {
					break;
				}
			}
		} else {
			const page = await get(url);
			if (page && /html/.test(mimeOf(page))) {
				const head = await readHead(
					new Response(await start(page, MAX_PAGE), {
						headers: { "content-type": "text/html; charset=utf-8" },
					}),
					page.url || url,
				);
				({ title } = head);
				const picture = head.image ? await get(head.image) : null;
				if (picture) {
					await keep(env, id, picture);
				}
			} else if (page) {
				await keep(env, id, page);
			}
		}
	} catch (error) {
		console.error("preview failed", id, error);
	}
	await env.DB.prepare(
		"UPDATE entries SET title = CASE WHEN title = '' THEN ? ELSE title END, updated_at = ? WHERE id = ?",
	)
		.bind(title.slice(0, 300), Date.now(), id)
		.run();
	await index(env, id);
}

/**
 * The find that already has this link, so saving it twice keeps one. Anything new you wrote is added to it.
 * Asking again with the same words, as a retry does, changes nothing.
 */
export async function knownFind(
	env: Bindings,
	id: string,
	meta: string,
	body: string,
): Promise<string | null> {
	const { url } = JSON.parse(meta) as { url?: unknown };
	if (!isLink(url)) {
		return null;
	}
	const { results } = await env.DB.prepare(
		`SELECT id, body, json_extract(meta, '$.url') AS url FROM live
			WHERE kind = 'find' AND json_extract(meta, '$.url') IS NOT NULL`,
	).all<{ id: string; body: string; url: string }>();
	const wanted = cleanLink(url);
	const known = results.find((r) => isLink(r.url) && cleanLink(r.url) === wanted);
	if (!known || known.id === id) {
		return null;
	}
	const words = body.trim();
	if (words && !known.body.includes(words)) {
		await env.DB.prepare("UPDATE entries SET body = ?, updated_at = ? WHERE id = ?")
			.bind([known.body, words].filter(Boolean).join("\n"), Date.now(), known.id)
			.run();
		await index(env, known.id);
	}
	return known.id;
}

/** Works out what a find is when the app that saved it didn't say. */
export const findMeta = (meta: { url?: unknown }): object =>
	isLink(meta.url) ? { type: typeOfLink(meta.url), ...meta, url: cleanLink(meta.url) } : meta;
