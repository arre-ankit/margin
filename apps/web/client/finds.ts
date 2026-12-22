/** What a find is. The server uses this file too, so both sides agree. */
export type FindType = "picture" | "clip" | "link" | "video" | "skill";

export const youtubeId = (url: string) =>
	/(?:youtube\.com\/(?:watch\?(?:.*&)?v=|shorts\/|live\/|embed\/)|youtu\.be\/)([\w-]{11})/.exec(
		url,
	)?.[1];

/** What an address leads to, as far as the address itself says. */
export function typeOfLink(url: string): FindType {
	const { hostname, pathname } = new URL(url);
	if (/\.(?:gif|gifv|mp4|m4v|mov|webm)$/i.test(pathname)) {
		return "clip";
	}
	if (/\.(?:png|jpe?g|webp|avif|heic)$/i.test(pathname)) {
		return "picture";
	}
	if (youtubeId(url) || /(?:^|\.)(?:vimeo|loom)\.com$/.test(hostname)) {
		return "video";
	}
	return /(?:^|\.)skills\.sh$|^skillsmp\.com$/.test(hostname) || /\/skill\.md$/i.test(pathname)
		? "skill"
		: "link";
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
