import DOMPurify from "dompurify";
import { marked } from "marked";
import { useEffect, useMemo, useRef, useState } from "react";
import type { ReactNode } from "react";
import {
	api,
	create,
	createWithFile,
	fileUrl,
	link,
	patch,
	remove,
	upload,
	useApi,
} from "./api.ts";
import type { Entry, Kind, Meta } from "./api.ts";
import { youtubeId } from "./finds.ts";
import { DrawPad, InkPreview, toPng } from "./ink.tsx";
import { markdownFrom, tableFromTabs } from "./rich.ts";
import { A } from "./router.tsx";
import { resultOf } from "./problems.ts";
import { FINDS, KINDS, RESULTS, WORDS } from "./words.ts";

export const KIND_LABEL: Record<Kind, string> = {
	book: KINDS.book.one,
	chapter: KINDS.chapter.one,
	video: KINDS.video.one,
	problem: KINDS.problem.one,
	note: KINDS.note.one,
	snippet: KINDS.snippet.one,
	find: KINDS.find.one,
};
export const clock = (t: number) => {
	const s = Math.floor(t);
	const pad = (n: number) => String(n).padStart(2, "0");
	return s >= 3600
		? `${Math.floor(s / 3600)}:${pad(Math.floor(s / 60) % 60)}:${pad(s % 60)}`
		: `${Math.floor(s / 60)}:${pad(s % 60)}`;
};
/** Where an entry opens. A snippet opens inside the thing it was written in. */
export const pathOf = (e: Entry) =>
	e.kind === "find"
		? `/finds/${e.id}`
		: e.kind === "snippet" && e.parent_id
			? `/e/${e.parent_id}?note=${e.id}`
			: `/e/${e.id}`;
/** Markdown as the words you'd read out. */
export const plainText = (text: string) =>
	text
		.replaceAll(/^[|\s:-]+$|^\s*(?:\||#+ |```\w*)/gm, "")
		.replaceAll(/\s*(?:(?<!\\)\||\t)\s*/g, " · ")
		.replaceAll(/\\(?=[\\`*[\]<|_.)#+>-])/g, "")
		.replaceAll(/[#*`>_]/g, "")
		.replaceAll(/^[\s·]+|[\s·]+$/g, "");
export function nameOf(e: Entry): string {
	if (e.title) {
		return e.title;
	}
	const text = plainText(e.body || e.extra);
	if (text) {
		return text.length > 90 ? `${text.slice(0, 90)}…` : text;
	}
	const type = e.meta.type;
	if (e.kind === "find") {
		return e.meta.url
			? hostOf(e.meta.url)
			: (FINDS.find((f) => f.id === type)?.one ?? KINDS.find.one);
	}
	if (e.meta.result) {
		return resultOf(e.meta.result)?.label ?? "";
	}
	return type === "ink" || type === "drawing"
		? WORDS.drawing
		: type === "image"
			? WORDS.picture
			: "Untitled";
}
export const originOf = (e: Entry) =>
	[
		e.grand_title,
		e.parent_title,
		e.meta.anchor && `p. ${e.meta.anchor.page}`,
		e.meta.t !== undefined && clock(e.meta.t),
	]
		.filter(Boolean)
		.join(" · ");

export function Markdown({ text }: { text: string }) {
	const html = useMemo(
		() => DOMPurify.sanitize(marked.parse(text, { async: false, breaks: true, gfm: true })),
		[text],
	);
	return <div className="md" dangerouslySetInnerHTML={{ __html: html }} />;
}

/** What was kept from somewhere else. Tables and lists keep their shape, even ones first saved as plain text. */
export function Quote({ e }: { e: Entry }) {
	const shape = e.meta.rich ? e.extra : tableFromTabs(e.extra);
	return shape ? (
		<blockquote className="rich">
			<Markdown text={shape} />
		</blockquote>
	) : (
		<blockquote>{e.extra}</blockquote>
	);
}

export const oneUrl = (text: string) => /^https?:\/\/\S+$/i.exec(text.trim())?.[0];
export const hostOf = (url: string) => {
	try {
		return new URL(url).hostname.replace(/^www\./, "");
	} catch {
		return url;
	}
};
/** "two-sum" from a LeetCode problem's address. */
export const leetcodeSlug = (url: string) =>
	/leetcode\.com\/(?:contest\/[\w-]+\/)?problems\/([\w-]+)/i.exec(url)?.[1].toLowerCase();
const titleOf = (slug: string) =>
	slug
		.split("-")
		.map((w) => (w[0] ?? "").toUpperCase() + w.slice(1))
		.join(" ");
export const safeUrl = (url: string) => (/^https?:\/\//i.test(url) ? url : undefined);

/** Make a video or problem from a pasted address, or null if it's neither. */
export async function createFromUrl(url: string, topic: string | null): Promise<Entry | null> {
	const yt = youtubeId(url);
	if (yt) {
		// The same video twice would split its notes over two pages.
		const known = (await api<Entry[]>("/entries?kind=video")).find((v) => v.meta.youtube === yt);
		if (known) {
			return known;
		}
		const { title, author, ...details } = await api<{ title: string; author: string }>(
			`/youtube/${yt}`,
		);
		return create({
			kind: "video",
			topic,
			title: title || "YouTube video",
			meta: {
				url: `https://www.youtube.com/watch?v=${yt}`,
				youtube: yt,
				...(author && { author }),
				...details,
			},
		});
	}
	const slug = leetcodeSlug(url);
	if (!slug) {
		return null;
	}
	const known = (await api<Entry[]>("/entries?kind=problem")).find(
		(p) => (p.meta.leetcode ?? leetcodeSlug(p.meta.url ?? "")) === slug,
	);
	if (known) {
		return known;
	}
	const { title, ...details } = await api<{ title: string }>(`/leetcode/${slug}`);
	return create({
		kind: "problem",
		topic: topic ?? "DSA",
		title: title || titleOf(slug),
		meta: { url: `https://leetcode.com/problems/${slug}/`, leetcode: slug, ...details },
	});
}

type Mode = "text" | "code" | "draw" | "artifact";
const LANGUAGES = [
	"Python",
	"Java",
	"C++",
	"JavaScript",
	"TypeScript",
	"Go",
	"Rust",
	"SQL",
	"Other",
];

export function Composer({
	parentId = null,
	topic = null,
	meta,
	placeholder = WORDS.writeNote,
	start = "text",
	results = false,
	onAdded,
}: {
	parentId?: string | null;
	topic?: string | null;
	meta?: () => Meta;
	placeholder?: string;
	start?: Mode;
	/** Save by saying how a try at a problem went, with or without any words. */
	results?: boolean;
	onAdded?: (e: Entry) => void;
}) {
	const [mode, setMode] = useState<Mode>(start);
	const [text, setText] = useState("");
	const [title, setTitle] = useState("");
	const [language, setLanguage] = useState(() => localStorage.getItem("language") ?? "Python");
	const [busy, setBusy] = useState(false);
	const [error, setError] = useState("");
	const picker = useRef<HTMLInputElement>(null);

	const base = (m: Meta, rest: Partial<Entry> = {}) => ({
		kind: "snippet" as const,
		parent_id: parentId,
		topic,
		...rest,
		meta: { ...meta?.(), ...m },
	});
	const run = async (job: () => Promise<Entry | null>) => {
		setBusy(true);
		setError("");
		try {
			const added = await job();
			setText("");
			setTitle("");
			setMode(start);
			if (added) {
				onAdded?.(added);
			}
		} catch (error_) {
			setError((error_ as Error).message);
		} finally {
			setBusy(false);
		}
	};
	const addFile = (file: File) => {
		if (file.type.startsWith("image/") && file.type !== "image/svg+xml") {
			return void run(() =>
				createWithFile(base({ type: "image" }, { body: text }), file, file.name),
			);
		}
		if (/\.(html?|svg)$/i.test(file.name)) {
			return void run(async () =>
				create(
					base(
						{ type: "artifact", html: await file.text() },
						{ title: file.name.replace(/\.\w+$/, "") },
					),
				),
			);
		}
		setError("Add a picture. For an .html or .svg file, choose Artifact.");
	};
	const save = (result?: string) => {
		const value = text.trim();
		if (result) {
			return void run(async () => {
				if (mode === "code" && value) {
					localStorage.setItem("language", language);
					return create(base({ type: "code", language, result }, { body: text.trimEnd() }));
				}
				return create(base({ type: "text", result }, { body: value }));
			});
		}
		if (!value || busy || results) {
			return;
		}
		void run(async () => {
			if (mode === "code") {
				localStorage.setItem("language", language);
				return create(base({ type: "code", language }, { body: text.trimEnd() }));
			}
			const url = oneUrl(value);
			if (mode === "artifact") {
				if (url) {
					return create(base({ type: "artifact", url }, { title: title || "Claude artifact" }));
				}
				if (!/<\w+[\s>]/.test(value)) {
					throw new Error("Paste the artifact's link, or its HTML or SVG code.");
				}
				return create(base({ type: "artifact", html: text }, { title: title || "Artifact" }));
			}
			if (url) {
				const made = parentId ? null : await createFromUrl(url, topic);
				if (made) {
					return made;
				}
				const claude = /(^|\.)claude\.(ai|site)$/.test(hostOf(url));
				return create(
					base(
						{ type: claude ? "artifact" : "link", url },
						{ title: claude ? "Claude artifact" : hostOf(url) },
					),
				);
			}
			return create(base({ type: "text" }, { body: value }));
		});
	};
	if (mode === "draw") {
		return (
			<DrawPad
				onCancel={() => setMode(start)}
				onSave={async (strokes, height) => {
					const png = await toPng(strokes, height);
					const added = await createWithFile(
						base({ type: "drawing", strokes, height }),
						png,
						"drawing.png",
					);
					setMode(start);
					onAdded?.(added);
				}}
			/>
		);
	}
	return (
		<form
			className={`composer mode-${mode}`}
			onSubmit={(e) => {
				e.preventDefault();
				save();
			}}
			onDragOver={(e) => e.preventDefault()}
			onDrop={(e) => {
				const file = e.dataTransfer.files[0];
				if (!file) {
					return;
				}
				e.preventDefault();
				addFile(file);
			}}
		>
			{mode === "artifact" && (
				<input
					aria-label="Artifact name"
					placeholder="Name, e.g. Consistent hashing ring"
					value={title}
					onChange={(e) => setTitle(e.target.value)}
				/>
			)}
			<textarea
				aria-label={placeholder}
				placeholder={
					mode === "code" && !results
						? "Paste or write your code"
						: mode === "artifact"
							? "Paste a Claude artifact link, or its HTML or SVG"
							: placeholder
				}
				rows={mode === "text" ? 2 : 6}
				spellCheck={mode === "text"}
				value={text}
				onChange={(e) => setText(e.target.value)}
				onPaste={(e) => {
					const file = e.clipboardData.files[0];
					const plain = e.clipboardData.getData("text/plain");
					// Copying a table can put a picture of it on the clipboard too. The table itself is better.
					const shaped =
						mode === "text" && plain && !oneUrl(plain)
							? (markdownFrom(e.clipboardData.getData("text/html")) ?? tableFromTabs(plain))
							: null;
					if (shaped) {
						e.preventDefault();
						// Goes in as typing would, so undo works.
						document.execCommand("insertText", false, shaped);
						return;
					}
					if (!file || plain) {
						return;
					}
					e.preventDefault();
					addFile(file);
				}}
				onKeyDown={(e) => {
					if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) {
						e.preventDefault();
						save();
					}
					if (e.key === "Tab" && mode === "code" && !e.shiftKey && text) {
						e.preventDefault();
						const el = e.currentTarget;
						el.setRangeText("    ", el.selectionStart, el.selectionEnd, "end");
						setText(el.value);
					}
				}}
			/>
			<div className="row wrap">
				<div className="modes" role="group" aria-label="Kind of note">
					<button type="button" aria-pressed={mode === "text"} onClick={() => setMode("text")}>
						Text
					</button>
					<button type="button" aria-pressed={mode === "code"} onClick={() => setMode("code")}>
						{WORDS.code}
					</button>
					{!results && (
						<>
							<button type="button" onClick={() => setMode("draw")}>
								{WORDS.drawing}
							</button>
							<button
								type="button"
								onClick={() => {
									picker.current!.accept = "image/*";
									picker.current!.click();
								}}
							>
								{WORDS.picture}
							</button>
							<button
								type="button"
								aria-pressed={mode === "artifact"}
								onClick={() => setMode("artifact")}
							>
								Artifact
							</button>
						</>
					)}
				</div>
				{mode === "artifact" && (
					<button
						type="button"
						onClick={() => {
							picker.current!.accept = ".html,.svg";
							picker.current!.click();
						}}
					>
						Choose file
					</button>
				)}
				{mode === "code" && (
					<select
						aria-label="Language"
						value={language}
						onChange={(e) => setLanguage(e.target.value)}
					>
						{LANGUAGES.map((l) => (
							<option key={l}>{l}</option>
						))}
					</select>
				)}
				<span className="grow" />
				{!results && (text || busy) && (
					<button type="submit" className="primary" disabled={busy || !text.trim()} title="⌘ Enter">
						{busy ? "Saving…" : "Save"}
					</button>
				)}
			</div>
			{results && (
				<div className="row wrap results" role="group" aria-label={WORDS.howDidItGo}>
					<span>{WORDS.howDidItGo}</span>
					{RESULTS.map((r) => (
						<button key={r.id} type="button" disabled={busy} onClick={() => save(r.id)}>
							{r.label}
						</button>
					))}
				</div>
			)}
			<input
				ref={picker}
				type="file"
				hidden
				onChange={(e) => {
					const file = e.target.files?.[0];
					if (file) {
						addFile(file);
					}
					e.target.value = "";
				}}
			/>
			{error && (
				<p className="error" role="alert">
					{error}
				</p>
			)}
		</form>
	);
}

export function SnippetBody({ e }: { e: Entry }) {
	const { type, strokes, url, html, language } = e.meta;
	const media = fileUrl(e, "media");
	const href = url && safeUrl(url);
	let main: ReactNode = null;
	if (type === "quote") {
		main = <Quote e={e} />;
	} else if (type === "code") {
		return (
			<figure className="code">
				<figcaption>{language}</figcaption>
				<pre>
					<code>{e.body}</code>
				</pre>
			</figure>
		);
	} else if (type === "drawing" || type === "ink") {
		main = <InkPreview strokes={strokes ?? []} label={e.extra || WORDS.drawing} />;
	} else if (type === "image" && media) {
		main = <img src={media} alt={e.body || e.extra || WORDS.picture} loading="lazy" />;
	} else if (type === "artifact" && html) {
		main = (
			<>
				<strong>{e.title}</strong>
				{/* No same-origin access: a pasted artifact can run, but can't touch your notes. */}
				<iframe
					title={e.title}
					srcDoc={html}
					sandbox="allow-scripts"
					loading="lazy"
					allowFullScreen
				/>
				<button
					type="button"
					className="full"
					onClick={(ev) =>
						void ev.currentTarget.parentElement?.querySelector("iframe")?.requestFullscreen()
					}
				>
					Full screen
				</button>
			</>
		);
	} else if (href) {
		main = (
			<a className="out" href={href} target="_blank" rel="noreferrer">
				<strong>{e.title}</strong>
				<span>{hostOf(href)} ↗</span>
			</a>
		);
	}
	return (
		<>
			{main}
			{e.body && <Markdown text={e.body} />}
		</>
	);
}

/** Two taps to delete, so nothing disappears by accident. */
export function DeleteButton({
	onDelete,
	label = WORDS.delete,
	sureLabel = WORDS.moveToTrash,
}: {
	onDelete: () => Promise<void>;
	label?: string;
	sureLabel?: string;
}) {
	const [sure, setSure] = useState(false);
	useEffect(() => {
		if (!sure) {
			return;
		}
		const t = setTimeout(() => setSure(false), 4000);
		return () => clearTimeout(t);
	}, [sure]);
	return (
		<button
			type="button"
			className={sure ? "danger" : ""}
			onClick={() => (sure ? void onDelete() : setSure(true))}
		>
			{sure ? sureLabel : label}
		</button>
	);
}

export function LinkPicker({ entry, onClose }: { entry: Entry; onClose: () => void }) {
	const ref = useRef<HTMLDialogElement>(null);
	const [q, setQ] = useState("");
	const [error, setError] = useState("");
	useEffect(() => ref.current!.showModal(), []);
	const found = useApi<Array<Entry>>(
		q.trim() ? `/search?q=${encodeURIComponent(q.trim())}` : `/entries/${entry.id}/related`,
	);
	const options = (found.data ?? []).filter((o) => o.id !== entry.id);
	return (
		<dialog ref={ref} onClose={onClose} aria-label={WORDS.linkTo}>
			<div className="row">
				<h2 className="grow">{WORDS.linkTo}</h2>
				<button type="button" onClick={() => ref.current!.close()}>
					Close
				</button>
			</div>
			<input
				type="search"
				autoFocus
				placeholder={WORDS.searchLibrary}
				aria-label={WORDS.searchLibrary}
				value={q}
				onChange={(e) => setQ(e.target.value)}
			/>
			{error && <p className="error">{error}</p>}
			<ul className="links">
				{options.map((o) => (
					<li key={o.id}>
						<button
							type="button"
							className="link-row"
							onClick={() =>
								void link(entry.id, o.id).then(
									() => ref.current?.close(),
									(error_: Error) => setError(error_.message),
								)
							}
						>
							<LinkText e={o} />
						</button>
					</li>
				))}
			</ul>
			{found.data && !options.length && (
				<p className="muted">
					{q ? "Nothing matches that." : "Search for a book, chapter, video, problem or page."}
				</p>
			)}
		</dialog>
	);
}

export function LinkText({ e }: { e: Entry }) {
	return (
		<span className="link-text">
			<span className="name">{nameOf(e)}</span>
			<small>{[KIND_LABEL[e.kind], originOf(e) || e.topic].filter(Boolean).join(" · ")}</small>
		</span>
	);
}

export function Source({ app, title, url }: { app?: string; title?: string; url?: string }) {
	const label = title || app;
	const href = url && safeUrl(url);
	if (!label) {
		return null;
	}
	return href ? (
		<a className="origin" href={href} target="_blank" rel="noreferrer">
			{label} ↗
		</a>
	) : (
		<span className="origin">{title && app ? `${title} · ${app}` : label}</span>
	);
}

export function SnippetCard({
	e,
	origin = false,
	focused = false,
	onAnchor,
	onTime,
}: {
	e: Entry;
	origin?: boolean;
	focused?: boolean;
	onAnchor?: ((e: Entry) => void) | undefined;
	onTime?: ((t: number) => void) | undefined;
}) {
	const [editing, setEditing] = useState(false);
	const [linking, setLinking] = useState(false);
	const [text, setText] = useState(e.body);
	const [error, setError] = useState("");
	const ref = useRef<HTMLElement>(null);
	useEffect(() => {
		if (focused) {
			ref.current?.scrollIntoView({ block: "center" });
		}
	}, [focused]);
	const { type, anchor, t } = e.meta;
	const fail = (x: Error) => setError(x.message);
	if (editing && type === "drawing") {
		return (
			<DrawPad
				initial={e.meta.strokes ?? []}
				initialHeight={e.meta.height ?? 600}
				onCancel={() => setEditing(false)}
				onSave={async (strokes, height) => {
					await patch(e.id, { meta: { strokes, height } });
					await upload(e.id, "media", await toPng(strokes, height), "drawing.png");
					setEditing(false);
				}}
			/>
		);
	}
	return (
		<article
			ref={ref}
			id={`n-${e.id}`}
			className={`card snippet type-${type} ${focused ? "focused" : ""}`}
		>
			{editing ? (
				<form
					onSubmit={(ev) => {
						ev.preventDefault();
						patch(e.id, { body: text }).then(() => setEditing(false), fail);
					}}
				>
					{type === "quote" && <blockquote>{e.extra}</blockquote>}
					<textarea
						autoFocus
						aria-label="Your note"
						className={type === "code" ? "mono" : ""}
						placeholder={WORDS.ownWords}
						rows={Math.min(16, Math.max(3, text.split("\n").length + 1))}
						value={text}
						onChange={(ev) => setText(ev.target.value)}
						onKeyDown={(ev) => {
							if (ev.key === "Enter" && (ev.metaKey || ev.ctrlKey)) {
								ev.currentTarget.form!.requestSubmit();
							}
						}}
					/>
					<div className="row">
						<span className="grow" />
						<button type="button" onClick={() => setEditing(false)}>
							Cancel
						</button>
						<button type="submit" className="primary">
							Save
						</button>
					</div>
				</form>
			) : (
				<SnippetBody e={e} />
			)}
			{error && <p className="error">{error}</p>}
			<footer>
				{anchor && onAnchor && (
					<button type="button" className="chip" onClick={() => onAnchor(e)}>
						p. {anchor.page}
					</button>
				)}
				{t !== undefined && onTime && (
					<button type="button" className="chip" onClick={() => onTime(t)}>
						{clock(t)}
					</button>
				)}
				{origin && (e.parent_id || e.topic) && (
					<A className="origin" href={pathOf(e)}>
						{originOf(e) || e.topic}
					</A>
				)}
				{e.meta.source && <Source {...e.meta.source} />}
				<span className="grow" />
				<span className="actions">
					{!editing && type !== "ink" && (
						<button
							type="button"
							onClick={() => {
								setText(e.body);
								setEditing(true);
							}}
						>
							{type === "quote" && !e.body ? WORDS.addNote : WORDS.edit}
						</button>
					)}
					<button type="button" onClick={() => setLinking(true)}>
						{e.links ? `${WORDS.linked} ${e.links}` : WORDS.link}
					</button>
					<DeleteButton onDelete={() => remove(e.id).catch(fail)} />
				</span>
			</footer>
			{linking && <LinkPicker entry={e} onClose={() => setLinking(false)} />}
		</article>
	);
}
