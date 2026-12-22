import { index } from "./ai.ts";
import type { Bindings } from "./types.ts";

/**
 * Looks a YouTube video up without a key. Its page has everything: length, date and description.
 * If the page can't be read, YouTube's own preview service still gives the title and channel.
 */
const HOUR = 3_600_000;
const DAY = 86_400;

export type Mark = { t: number; title: string };
export type Video = {
	title: string;
	author: string;
	/** In seconds. */
	length?: number;
	/** Like 2017-10-05. */
	published?: string;
	chapters?: Mark[];
};

const TIME = String.raw`(?:\d{1,2}:)?\d{1,2}:\d{2}`;
const FIRST = new RegExp(
	String.raw`^[^\p{L}\p{N}]*(${TIME})(?:\s*[-–—]\s*${TIME})?[\s\-–—:|.)\]]+(\S.*)$`,
	"u",
);
const LAST = new RegExp(String.raw`^\s*(\S.*?)[\s\-–—:|([]+(${TIME})[\s)\]]*$`, "u");
const seconds = (clock: string) => clock.split(":").reduce((all, n) => all * 60 + Number(n), 0);

/** The chapters a description lists. Same rule as YouTube: at least three, in order, from 0:00. */
export function chaptersIn(description: string, length = Infinity): Mark[] {
	const marks: Mark[] = [];
	for (const line of description.split("\n")) {
		const first = FIRST.exec(line);
		const last = first ? null : LAST.exec(line);
		const [clock, title] = first ? [first[1], first[2]] : last ? [last[2], last[1]] : [];
		if (!clock || !title) {
			continue;
		}
		const t = seconds(clock);
		if (marks.length ? t > marks.at(-1)!.t && t < length : t === 0) {
			marks.push({ t, title: title.trim().slice(0, 200) });
		}
	}
	return marks.length >= 3 ? marks.slice(0, 200) : [];
}

/** One quoted value out of the data inside a YouTube page. */
function pick(page: string, name: string, from = 0): string {
	const at = page.indexOf(`"${name}":"`, from);
	if (at < 0) {
		return "";
	}
	const start = at + name.length + 3;
	let end = start + 1;
	while (end < page.length && page[end] !== '"') {
		end += page[end] === "\\" ? 2 : 1;
	}
	try {
		return JSON.parse(`${page.slice(start, end)}"`) as string;
	} catch {
		return "";
	}
}

export function readPage(page: string): Video | null {
	const details = page.indexOf('"videoDetails":{');
	if (details < 0) {
		return null;
	}
	const title = pick(page, "title", details);
	const length = Number(pick(page, "lengthSeconds", details)) || 0;
	const published = /^\d{4}-\d\d-\d\d/.exec(pick(page, "publishDate"))?.[0];
	const chapters = chaptersIn(pick(page, "shortDescription", details), length || Infinity);
	return {
		title,
		author: pick(page, "author", details),
		...(length && { length }),
		...(published && { published }),
		...(chapters.length && { chapters }),
	};
}

async function get(url: string): Promise<string | null> {
	try {
		const res = await fetch(url, {
			headers: { "accept-language": "en" },
			signal: AbortSignal.timeout(12_000),
			cf: { cacheEverything: true, cacheTtlByStatus: { "200-299": DAY, "300-599": 0 } },
		});
		return res.ok ? await res.text() : null;
	} catch {
		return null;
	}
}

export const isVideoId = (id: unknown): id is string =>
	typeof id === "string" && /^[\w-]{11}$/.test(id);

export async function findVideo(id: string): Promise<Video> {
	const page = await get(`https://www.youtube.com/watch?v=${id}`);
	const found = page && readPage(page);
	if (found && found.title) {
		return found;
	}
	console.warn("YouTube's page couldn't be read, so only the title and channel are known.");
	const preview = await get(
		`https://www.youtube.com/oembed?format=json&url=https://www.youtube.com/watch?v=${id}`,
	);
	try {
		const info = JSON.parse(preview ?? "{}") as { title?: string; author_name?: string };
		return { title: info.title ?? "", author: info.author_name ?? "" };
	} catch {
		return { title: "", author: "" };
	}
}

/**
 * Fills in what a saved video is missing, wherever it was saved from. Anything already there wins.
 * If YouTube doesn't answer, opening the video tries again, at most once an hour.
 */
export async function fillVideo(env: Bindings, id: string): Promise<void> {
	const row = await env.DB.prepare("SELECT meta FROM live WHERE id = ? AND kind = 'video'")
		.bind(id)
		.first<{ meta: string }>();
	const meta = JSON.parse(row?.meta ?? "{}") as {
		youtube?: unknown;
		length?: number;
		checked?: number;
	};
	const now = Date.now();
	if (!isVideoId(meta.youtube) || meta.length || (meta.checked ?? 0) > now - HOUR) {
		return;
	}
	await env.DB.prepare("UPDATE entries SET meta = json_set(meta, '$.checked', ?) WHERE id = ?")
		.bind(now, id)
		.run();
	const { title, ...details } = await findVideo(meta.youtube);
	if (!title) {
		return;
	}
	await env.DB.prepare(
		`UPDATE entries SET title = CASE WHEN title IN ('', 'YouTube video') THEN ?1 ELSE title END,
			meta = json_patch(?2, meta), updated_at = ?3 WHERE id = ?4`,
	)
		.bind(title.slice(0, 300), JSON.stringify(details), now, id)
		.run();
	await index(env, id);
}
