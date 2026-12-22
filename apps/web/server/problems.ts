import { index } from "./ai.ts";
import type { Bindings } from "./types.ts";

/** Looks a LeetCode problem up, the way LeetCode's own page does. No account or key needed. */
const HOUR = 3_600_000;

export type Problem = {
	title: string;
	/** As LeetCode writes it. Not always digits: "LCP 01". */
	number?: string;
	difficulty?: string;
	patterns?: string[];
	/** The first example, input and output only. */
	example?: string;
};

export const isSlug = (slug: unknown): slug is string =>
	typeof slug === "string" && /^[a-z\d-]{1,120}$/.test(slug);

/** "two-sum" from a problem's address. */
export const slugIn = (url: string): string | undefined =>
	/leetcode\.com\/(?:contest\/[\w-]+\/)?problems\/([\w-]+)/i.exec(url)?.[1].toLowerCase();

/** The name an address suggests, used until the real one is known. */
export const titleOf = (slug: string): string =>
	slug
		.split("-")
		.filter(Boolean)
		.map((w) => w[0].toUpperCase() + w.slice(1))
		.join(" ");

const ENTITIES: Record<string, string> = {
	"&nbsp;": " ",
	"&lt;": "<",
	"&gt;": ">",
	"&quot;": '"',
	"&#39;": "'",
	"&amp;": "&",
};

/** The first example out of a problem's description. The explanation is left out: it can give the answer away. */
export function exampleIn(html: string): string {
	const text = html
		.replaceAll(/<sup>(.*?)<\/sup>/g, "^$1")
		.replaceAll(/<[^>]+>/g, "")
		.replaceAll(/&(?:nbsp|lt|gt|quot|#39|amp);/g, (e) => ENTITIES[e])
		.replaceAll("\r", "");
	const found = /Example\s*1?:\s*([\s\S]*?)(?=Explanation|Example\s*\d*:|Constraints:|$)/.exec(
		text,
	);
	return (found?.[1] ?? "")
		.replaceAll(/[ \t]+$/gm, "")
		.replaceAll(/\n{2,}/g, "\n")
		.trim()
		.slice(0, 1500);
}

const QUERY =
	"query($slug:String!){question(titleSlug:$slug){questionFrontendId title difficulty topicTags{name} content}}";

export async function findProblem(slug: string): Promise<Problem> {
	try {
		const res = await fetch("https://leetcode.com/graphql", {
			method: "POST",
			headers: { "content-type": "application/json", referer: "https://leetcode.com" },
			body: JSON.stringify({ query: QUERY, variables: { slug } }),
			signal: AbortSignal.timeout(12_000),
		});
		if (!res.ok) {
			throw new Error(`status ${res.status}`);
		}
		const { data } = await res.json<{
			data?: {
				question?: {
					questionFrontendId?: string;
					title?: string;
					difficulty?: string;
					topicTags?: Array<{ name: string }>;
					content?: string | null;
				} | null;
			};
		}>();
		const q = data?.question;
		if (!q?.title) {
			return { title: "" };
		}
		const patterns = (q.topicTags ?? []).map((t) => t.name).slice(0, 20);
		const example = exampleIn(q.content ?? "");
		return {
			title: q.title,
			...(q.questionFrontendId && { number: q.questionFrontendId }),
			...(q.difficulty && { difficulty: q.difficulty }),
			...(patterns.length && { patterns }),
			...(example && { example }),
		};
	} catch (error) {
		console.warn("LeetCode couldn't be read, so only the problem's address is known.", error);
		return { title: "" };
	}
}

/**
 * Fills in what a saved problem is missing, wherever it was saved from. Anything already there wins.
 * If LeetCode doesn't answer, opening the problem tries again, at most once an hour.
 */
export async function fillProblem(env: Bindings, id: string): Promise<void> {
	const row = await env.DB.prepare("SELECT meta FROM live WHERE id = ? AND kind = 'problem'")
		.bind(id)
		.first<{ meta: string }>();
	const meta = JSON.parse(row?.meta ?? "{}") as {
		leetcode?: unknown;
		url?: unknown;
		difficulty?: string;
		checked?: number;
	};
	// Problems saved before Margin looked them up only have their address.
	const slug = meta.leetcode ?? slugIn(String(meta.url ?? ""));
	const now = Date.now();
	if (!isSlug(slug) || meta.difficulty || (meta.checked ?? 0) > now - HOUR) {
		return;
	}
	await env.DB.prepare("UPDATE entries SET meta = json_set(meta, '$.checked', ?) WHERE id = ?")
		.bind(now, id)
		.run();
	const { title, ...details } = await findProblem(slug);
	if (!title) {
		return;
	}
	await env.DB.prepare(
		`UPDATE entries SET title = CASE WHEN title IN ('', ?1) THEN ?2 ELSE title END,
			meta = json_patch(?3, meta), updated_at = ?4 WHERE id = ?5`,
	)
		.bind(
			titleOf(slug),
			title.slice(0, 300),
			JSON.stringify({ leetcode: slug, ...details }),
			now,
			id,
		)
		.run();
	await index(env, id);
}
