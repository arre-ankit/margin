import { useCallback, useEffect, useState } from "react";
import type { Stroke } from "./ink.tsx";
import type { Try } from "./problems.ts";

import type { FindType } from "./finds.ts";

export type Kind = "book" | "chapter" | "video" | "problem" | "note" | "snippet" | "find";
export type SnippetType =
	| "text"
	| "quote"
	| "drawing"
	| "ink"
	| "image"
	| "code"
	| "artifact"
	| "link"
	// What a find is. Its ribbon goes by this; see "finds" in words.json.
	| FindType;
/** Where a snippet came from in a PDF. Rects are fractions of the page: x, y, width, height. */
export type Anchor = { page: number; rects?: Array<[number, number, number, number]> };
/** A chapter of a video, and the second it starts at. */
export type Mark = { t: number; title: string };
export type Meta = {
	/** The width and height of a find's picture, so the wall can leave room before it loads. */
	size?: [number, number];
	type?: SnippetType;
	/** The topics after the first, which is the entry's own. */
	topics?: Array<string>;
	anchor?: Anchor;
	/** Other PDF pages a merged note was marked on. */
	also?: Array<Anchor>;
	strokes?: Array<Stroke>;
	height?: number;
	t?: number;
	stage?: string;
	language?: string;
	url?: string;
	html?: string;
	author?: string;
	youtube?: string;
	/** A video's length in seconds, the day it came out, and its own chapters. */
	length?: number;
	published?: string;
	chapters?: Array<Mark>;
	/** One of the watch states in words.json. Nothing means it's still to watch. */
	watch?: string;
	/** A LeetCode problem's name in its address, and what LeetCode says about it. */
	leetcode?: string;
	number?: string;
	difficulty?: string;
	patterns?: Array<string>;
	example?: string;
	/** Your one-line reminder of how a problem is solved. */
	trick?: string;
	/** How a try at a problem went. One of the results in words.json. */
	result?: string;
	startPage?: number;
	/** A highlight worth remembering above the rest. */
	key?: boolean;
	/** The highlight is Markdown: it was copied with tables, lists or other formatting. */
	rich?: boolean;
	/** Open Library's number for the book's cover. */
	cover?: number;
	/** Where a Mac capture was taken. */
	source?: { app?: string; title?: string; url?: string };
	/** Where the rest of a merged note came from. */
	sources?: Array<{ app?: string; title?: string; url?: string }>;
};
export type FileInfo = {
	id: string;
	role: "pdf" | "media";
	name: string;
	mime: string;
	size: number;
};
export type Entry = {
	id: string;
	kind: Kind;
	parent_id: string | null;
	topic: string | null;
	title: string;
	body: string;
	extra: string;
	meta: Meta;
	position: number;
	created_at: number;
	files: Array<FileInfo>;
	parent_title: string | null;
	parent_kind: Kind | null;
	grand_title: string | null;
	links: number;
	snippets: number;
	/** What is on a page, in order: the kind of each note and how long it is. */
	lines?: Array<[type: SnippetType | null, size: number]>;
	/** Every try at a problem. */
	tries?: Array<Try>;
	via?: string;
	deleted_at?: number | null;
	/** How many other things were deleted along with this one. */
	inside?: number;
};
export type EntryPage = {
	entry: Entry;
	trail: Array<Entry>;
	chapters: Array<Entry>;
	snippets: Array<Entry>;
	links: Array<Entry>;
};
export type NewEntry = Partial<Omit<Entry, "files">> & { kind: Kind; position?: number };

export class ApiError extends Error {
	constructor(
		message: string,
		readonly code?: string,
	) {
		super(message);
	}
}

export async function api<T>(path: string, method = "GET", body?: unknown): Promise<T> {
	const raw = body instanceof Blob;
	const headers: Record<string, string> = {};
	if (raw) {
		headers["content-type"] = body.type || "application/octet-stream";
	} else if (body !== undefined) {
		headers["content-type"] = "application/json";
	}
	const res = await fetch(`/api${path}`, {
		method,
		headers,
		body: raw ? body : body === undefined ? null : JSON.stringify(body),
	}).catch(() => {
		throw new ApiError("Can't reach the app. Check your connection and try again.");
	});
	const data = (await res.json().catch(() => ({}))) as T & { error?: string; code?: string };
	if (!res.ok) {
		if (data.code === "locked" || data.code === "unset") {
			window.dispatchEvent(new CustomEvent("locked", { detail: data }));
		}
		throw new ApiError(data.error ?? "Something went wrong. Try again.", data.code);
	}
	return data;
}

/** Tell every open view that the library changed. */
export const changed = (): void => {
	window.dispatchEvent(new Event("library"));
};

export async function create(entry: NewEntry): Promise<Entry> {
	const saved = await api<Entry>("/entries", "POST", entry);
	changed();
	return saved;
}
export async function patch(id: string, fields: Partial<Entry>): Promise<Entry> {
	const saved = await api<Entry>(`/entries/${id}`, "PATCH", fields);
	changed();
	return saved;
}
/** Moves it to the trash, along with everything in it. */
export async function remove(id: string): Promise<void> {
	await api(`/entries/${id}`, "DELETE");
	changed();
}
export async function link(a: string, b: string): Promise<void> {
	await api("/links", "POST", { a, b });
	changed();
}
export async function unlink(a: string, b: string): Promise<void> {
	await api(`/links/${a}/${b}`, "DELETE");
	changed();
}
export async function upload(
	id: string,
	role: "pdf" | "media",
	file: Blob,
	name = "file",
): Promise<Entry> {
	const saved = await api<Entry>(
		`/entries/${id}/files/${role}?name=${encodeURIComponent(name)}`,
		"PUT",
		file,
	);
	changed();
	return saved;
}

/** Create a snippet that carries a file, and don't leave a husk behind if the upload fails. */
export async function createWithFile(entry: NewEntry, file: Blob, name?: string): Promise<Entry> {
	const saved = await api<Entry>("/entries", "POST", entry);
	try {
		return await upload(saved.id, "media", file, name);
	} catch (error) {
		await api(`/entries/${saved.id}`, "DELETE")
			.then(() => api(`/trash/${saved.id}`, "DELETE"))
			.catch(() => {});
		changed();
		throw error;
	}
}

export const fileUrl = (e: Entry, role: "pdf" | "media"): string | undefined => {
	const file = e.files.find((f) => f.role === role);
	return file && `/api/files/${file.id}`;
};

/** `live` keeps an open page current, so Mac captures show up while you look at it. */
export function useApi<T>(
	path: string | null,
	live = false,
): { data?: T; error?: string; reload: () => void } {
	const [state, setState] = useState<{ path?: string; data?: T; error?: string }>({});
	const [tick, setTick] = useState(0);
	const reload = useCallback(() => setTick((n) => n + 1), []);
	useEffect(() => {
		window.addEventListener("library", reload);
		return () => window.removeEventListener("library", reload);
	}, [reload]);
	useEffect(() => {
		window.addEventListener("focus", reload);
		const timer =
			live && setInterval(() => document.visibilityState === "visible" && reload(), 4000);
		return () => {
			window.removeEventListener("focus", reload);
			if (timer) {
				clearInterval(timer);
			}
		};
	}, [reload, live]);
	useEffect(() => {
		if (!path) {
			return;
		}
		let current = true;
		api<T>(path).then(
			(data) => current && setState({ path, data }),
			(error: Error) => current && setState({ path, error: error.message }),
		);
		return () => {
			current = false;
		};
	}, [path, tick]);
	return state.path === path
		? {
				...(state.data !== undefined && { data: state.data }),
				...(state.error && { error: state.error }),
				reload,
			}
		: { reload };
}
