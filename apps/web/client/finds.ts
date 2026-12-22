import { FINDS } from "./words.ts";

/** Why you kept a find. The server uses this file too, so both sides agree. */
export type FindType = "inspiration" | "component" | "skill" | "tool" | "watch" | "random";

export const youtubeId = (url: string) =>
	/(?:youtube\.com\/(?:watch\?(?:.*&)?v=|shorts\/|live\/|embed\/)|youtu\.be\/)([\w-]{11})/.exec(
		url,
	)?.[1];

/** Whether opening it means watching it. */
export const plays = (url = "") =>
	Boolean(youtubeId(url)) || /^https?:\/\/(?:[^/]*\.)?(?:vimeo|loom)\.com\//i.test(url);

/** Where a link belongs, if its address already says so. The apps have the same rule in Model.swift. */
export function typeOfLink(url: string): FindType | undefined {
	const { hostname, pathname } = new URL(url);
	if (/\.(?:gif|gifv|mp4|m4v|mov|webm|png|jpe?g|webp|avif|heic)$/i.test(pathname)) {
		return "inspiration";
	}
	if (
		/\/skill\.md$/i.test(pathname) ||
		(/^(?:www\.)?github\.com$/.test(hostname) &&
			/^\/[^/]+\/(?:[\w.]+-)*skills?(?:[-/]|$)/i.test(pathname))
	) {
		return "skill";
	}
	return FINDS.find((f) => f.sites.some((site) => `.${hostname}`.endsWith(`.${site}`)))?.id as
		| FindType
		| undefined;
}

/** The command that installs a skill, worked out from where it lives. */
export function installOf(url: string): string | undefined {
	const at =
		/^https?:\/\/(?:www\.)?(skills\.sh|github\.com)\/([\w.-]+)\/([\w.-]+)(?:\/([^?#]*))?/i.exec(
			url,
		);
	if (!at) {
		return;
	}
	const [, site, owner, repo, rest = ""] = at;
	const skill =
		site.toLowerCase() === "skills.sh"
			? /^([\w.-]+)\/?$/.exec(rest)?.[1]
			: /\/([\w.-]+)\/skill\.md$/i.exec(rest)?.[1];
	return `npx skills add https://github.com/${owner}/${repo}${skill ? ` --skill ${skill}` : ""}`;
}

/** Skills are often passed around as the command that installs them. This is the page it stands for. */
export function linkOfCommand(text: string): string | undefined {
	const at =
		/^\s*(?:\$\s*)?(?:npx|bunx|pnpm dlx|yarn dlx)\s+(?:-y\s+)?skills(?:@\S+)?\s+add\s+(?:https:\/\/github\.com\/)?([\w.-]+)\/([\w.-]+?)(?:\.git)?(?:@([\w.-]+))?(?:\s+(.*))?\s*$/i.exec(
			text,
		);
	if (!at) {
		return;
	}
	const [, owner, repo, named, rest = ""] = at;
	const skill = named ?? /(?:^|\s)(?:--skill|-s)[\s=]+([\w.-]+)/.exec(rest)?.[1];
	return skill
		? `https://skills.sh/${owner}/${repo}/${skill}`
		: `https://github.com/${owner}/${repo}`;
}

/** The same page, however it was shared: without the parts that only say where the click came from. */
export function cleanLink(url: string): string {
	const u = new URL(url);
	const extra = /^(?:utm_\w+|fbclid|gclid|igsh|igshid|si|ref_src)$/;
	const kept = [...u.searchParams].filter(([key]) => !extra.test(key));
	if (kept.length < u.searchParams.size) {
		u.search = new URLSearchParams(kept).toString();
	}
	const id = youtubeId(url);
	return id ? `https://www.youtube.com/watch?v=${id}` : u.href;
}
