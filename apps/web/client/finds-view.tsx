import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { CSSProperties } from "react";
import { changed, create, createWithFile, patch, remove, unlink, upload, useApi } from "./api.ts";
import type { Entry, EntryPage } from "./api.ts";
import { installOf, linkOfCommand, plays, typeOfLink, youtubeId } from "./finds.ts";
import type { FindType } from "./finds.ts";
import { day } from "./problems.ts";
import { A, go } from "./router.tsx";
import {
	DeleteButton,
	hostOf,
	LinkPicker,
	Markdown,
	nameOf,
	oneUrl,
	pathOf,
	safeUrl,
} from "./snippets.tsx";
import { FINDS, KINDS, WORDS } from "./words.ts";

const kindOf = (e: Entry) => FINDS.find((f) => f.id === e.meta.type) ?? FINDS.at(-1)!;
/** Words you kept, with no page or picture behind them. */
const isWords = (e: Entry) => Boolean(e.extra) && !e.meta.url && !mediaOf(e);
const ink = (color: string) => ({ "--ribbon": color }) as CSSProperties;
const mediaOf = (e: Entry) => e.files.find((f) => f.role === "media");
const wallPath = (q: string, only: string, id = "") => {
	const params = new URLSearchParams({ ...(q && { q }), ...(only && { only }) }).toString();
	return `/finds${id && `/${id}`}${params && `?${params}`}`;
};

/** A skill file starts with settings for the app that runs it. */
const wordsOf = (text: string) => text.replace(/^---\n[\s\S]*?\n---\n/, "").trim();
const plainWords = (text: string) =>
	wordsOf(text)
		.replaceAll(/^#+ .*\n+/g, "")
		.replaceAll(/[*`]/g, "");

/** Plays while it can be seen, without sound, like the thing it was kept for. */
function Clip({ src, controls = false }: { src: string; controls?: boolean }) {
	const ref = useRef<HTMLVideoElement>(null);
	const [still] = useState(() => matchMedia("(prefers-reduced-motion: reduce)").matches);
	useEffect(() => {
		const video = ref.current!;
		if (still) {
			return;
		}
		const seen = new IntersectionObserver(([at]) => {
			if (at.isIntersecting) {
				video.play().catch(() => {});
			} else {
				video.pause();
			}
		});
		seen.observe(video);
		return () => seen.disconnect();
	}, [still]);
	return (
		<video ref={ref} src={src} muted loop playsInline preload="metadata" controls={controls} />
	);
}

/** The thing itself, as it looks on the wall. */
function Face({ e }: { e: Entry }) {
	const media = mediaOf(e);
	const [w, h] = e.meta.size ?? [];
	// A very tall screenshot shows its top, so it doesn't take over the wall.
	const shape = w && h ? { aspectRatio: String(Math.max(w / h, 0.56)) } : undefined;
	if (media) {
		return (
			<span className="face" style={shape}>
				{media.mime.startsWith("video/") ? (
					<Clip src={`/api/files/${media.id}`} />
				) : (
					<img src={`/api/files/${media.id}`} alt="" loading="lazy" />
				)}
				{plays(e.meta.url) && <span className="play" aria-hidden="true" />}
			</span>
		);
	}
	if (e.extra) {
		return (
			<span className="face words">
				{e.title && <b>{e.title}</b>}
				{plainWords(e.extra).slice(0, 360)}
			</span>
		);
	}
	return <span className="face plain">{e.meta.url ? hostOf(e.meta.url) : kindOf(e).one}</span>;
}

function Card({ e, onOpen }: { e: Entry; onOpen: () => void }) {
	const kind = kindOf(e);
	return (
		<a
			href={pathOf(e)}
			className="find"
			style={ink(kind.color)}
			onClick={(event) => {
				if (event.metaKey || event.ctrlKey || event.shiftKey || event.button) {
					return;
				}
				event.preventDefault();
				onOpen();
			}}
		>
			<Face e={e} />
			<span className="mark-ribbon" aria-hidden="true" />
			<span className="caption">
				{(e.body || e.title || e.meta.url) && <strong>{e.body || nameOf(e)}</strong>}
				<small>{[kind.one, e.meta.url && hostOf(e.meta.url)].filter(Boolean).join(" · ")}</small>
			</span>
		</a>
	);
}

function useColumns(): number {
	const count = () => {
		const room = window.innerWidth;
		return room < 560 ? 2 : Math.max(2, Math.min(6, Math.floor((room - 48) / 262)));
	};
	const [n, setN] = useState(count);
	useEffect(() => {
		const on = () => setN(count());
		window.addEventListener("resize", on);
		return () => window.removeEventListener("resize", on);
	}, []);
	return n;
}

/** Roughly how tall a card is compared to its width, to keep the columns even. */
function tall(e: Entry): number {
	const [w, h] = e.meta.size ?? [];
	return 0.3 + (w && h ? Math.min(h / w, 1.8) : mediaOf(e) ? 0.6 : e.extra ? 0.9 : 0.75);
}

/** The same order for as long as the number stays the same. */
const mixed = (id: string, seed: number) => {
	let n = seed;
	for (const c of id) {
		n = Math.imul(n ^ c.charCodeAt(0), 16_777_619);
	}
	return n >>> 0;
};

export function Finds({ id, q, only }: { id: string | null; q: string; only: string }) {
	const all = useApi<Array<Entry>>("/entries?kind=find", true);
	const found = useApi<Array<Entry>>(q ? `/search?kind=find&q=${encodeURIComponent(q)}` : null);
	const [text, setText] = useState(q);
	const [seed, setSeed] = useState(0);
	const [saving, setSaving] = useState<{ file?: File; text?: string } | null>(null);
	const [over, setOver] = useState(false);
	const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
	const n = useColumns();
	useEffect(() => () => clearTimeout(timer.current), []);

	useEffect(() => {
		const open = () => setSaving({});
		// Paste anywhere on this side to save it.
		const paste = (e: ClipboardEvent) => {
			if ((e.target as Element).closest("input, textarea, dialog")) {
				return;
			}
			const file = e.clipboardData?.files[0];
			const words = e.clipboardData?.getData("text/plain").trim();
			if (file || words) {
				e.preventDefault();
				setSaving(file ? { file } : { text: words! });
			}
		};
		window.addEventListener("save-find", open);
		window.addEventListener("paste", paste);
		return () => {
			window.removeEventListener("save-find", open);
			window.removeEventListener("paste", paste);
		};
	}, []);
	useEffect(() => {
		let inside = 0;
		const count = (by: number) => (e: DragEvent) => {
			if (!e.dataTransfer?.types.some((t) => t === "Files" || t === "text/uri-list")) {
				return;
			}
			inside = Math.max(0, inside + by);
			setOver(inside > 0);
		};
		const [enter, leave] = [count(1), count(-1)];
		const hold = (e: DragEvent) => e.preventDefault();
		const drop = (e: DragEvent) => {
			e.preventDefault();
			inside = 0;
			setOver(false);
			const file = e.dataTransfer?.files[0];
			const link = e.dataTransfer?.getData("text/uri-list").split("\n")[0];
			if (file || link) {
				setSaving(file ? { file } : { text: link! });
			}
		};
		window.addEventListener("dragenter", enter);
		window.addEventListener("dragleave", leave);
		window.addEventListener("dragover", hold);
		window.addEventListener("drop", drop);
		return () => {
			window.removeEventListener("dragenter", enter);
			window.removeEventListener("dragleave", leave);
			window.removeEventListener("dragover", hold);
			window.removeEventListener("drop", drop);
		};
	}, []);

	const list = q ? found.data : all.data;
	const shown = useMemo(() => {
		const some = (list ?? []).filter((e) => !only || kindOf(e).id === only);
		return seed ? some.toSorted((a, b) => mixed(a.id, seed) - mixed(b.id, seed)) : some;
	}, [list, only, seed]);
	const columns = useMemo(() => {
		const cols = Array.from({ length: n }, () => ({ height: 0, items: [] as Array<Entry> }));
		for (const e of shown) {
			const low = cols.reduce((a, b) => (b.height < a.height - 0.01 ? b : a));
			low.items.push(e);
			low.height += tall(e);
		}
		return cols;
	}, [shown, n]);

	const at = shown.findIndex((e) => e.id === id);
	const error = (q ? found.error : all.error) ?? "";
	return (
		<div className="finds">
			<h1 className="unseen">{KINDS.find.many}</h1>
			<div className="hanger">
				<div className="ribbons" role="group" aria-label="Show">
					{[{ id: "", many: WORDS.all, color: "" }, ...FINDS].map((f) => (
						<button
							key={f.id}
							type="button"
							className="ribbon"
							style={f.color ? ink(f.color) : undefined}
							aria-pressed={only === f.id}
							onClick={() => go(wallPath(q, f.id), true)}
						>
							{f.many}
						</button>
					))}
				</div>
				<div className="seek">
					<input
						type="search"
						aria-label={WORDS.searchFinds}
						placeholder={WORDS.searchFinds}
						value={text}
						onChange={(e) => {
							const { value } = e.target;
							setText(value);
							clearTimeout(timer.current);
							timer.current = setTimeout(() => go(wallPath(value.trim(), only), true), 200);
						}}
					/>
					<button
						type="button"
						disabled={shown.length < 3}
						onClick={() => setSeed(1 + Math.floor(Math.random() * 1e9))}
					>
						{WORDS.shuffle}
					</button>
					{seed > 0 && (
						<button type="button" onClick={() => setSeed(0)}>
							{WORDS.newest}
						</button>
					)}
				</div>
			</div>
			{error && <p className="error">{error}</p>}
			{list && !shown.length && (
				<div className="first-find">
					<p className="lead">{q ? `Nothing matches “${q}”.` : WORDS.noFinds}</p>
					{!q && (
						<>
							<p>{KINDS.find.empty}</p>
							<p>Paste it here, drop it here, or press the button.</p>
							<button type="button" className="primary" onClick={() => setSaving({})}>
								{WORDS.saveFind}
							</button>
						</>
					)}
				</div>
			)}
			<div className="find-wall" style={{ gridTemplateColumns: `repeat(${n}, minmax(0, 1fr))` }}>
				{columns.map((c, i) => (
					<div key={i}>
						{c.items.map((e) => (
							<Card key={e.id} e={e} onOpen={() => go(wallPath(q, only, e.id), false, true)} />
						))}
					</div>
				))}
			</div>
			{over && <div className="drop-here">{WORDS.dropFind}</div>}
			{id && (
				<FindView
					key={id}
					id={id}
					before={shown[at - 1]?.id}
					after={at < 0 ? undefined : shown[at + 1]?.id}
					onGo={(other) => go(wallPath(q, only, other), true)}
					onClose={() => go(wallPath(q, only), false, true)}
				/>
			)}
			{saving && (
				<SaveFind
					{...saving}
					onClose={() => setSaving(null)}
					onSaved={() => {
						setText("");
						go("/finds", true);
					}}
				/>
			)}
		</div>
	);
}

/** Text you change by clicking into it. It saves by itself when you pause or leave. */
function Inline({
	value,
	label,
	className,
	onSave,
}: {
	value: string;
	label: string;
	className: string;
	onSave: (text: string) => Promise<Entry>;
}) {
	const [text, setText] = useState(value);
	const [error, setError] = useState("");
	const now = useRef({ text: value, saved: value, onSave });
	now.current.onSave = onSave;
	const save = useCallback(() => {
		const { text: words, saved, onSave: send } = now.current;
		if (words.trim() === saved.trim()) {
			return;
		}
		now.current.saved = words;
		send(words.trim()).then(
			() => setError(""),
			(error_: Error) => {
				now.current.saved = saved;
				setError(error_.message);
			},
		);
	}, []);
	useEffect(() => {
		// Changed somewhere else, or filled in from the page. Never while you have unsaved words.
		if (now.current.text.trim() === now.current.saved.trim() && value !== now.current.text) {
			now.current = { ...now.current, text: value, saved: value };
			setText(value);
		}
	}, [value]);
	useEffect(() => {
		const timer = setTimeout(save, 900);
		return () => clearTimeout(timer);
	}, [text, save]);
	useEffect(() => save, [save]);
	return (
		<>
			<textarea
				className={className}
				aria-label={label}
				placeholder={label}
				rows={1}
				value={text}
				onChange={(e) => {
					now.current.text = e.target.value;
					setText(e.target.value);
				}}
				onBlur={save}
			/>
			{error && (
				<p className="error" role="alert">
					{error}
				</p>
			)}
		</>
	);
}

function Stage({ e }: { e: Entry }) {
	const media = mediaOf(e);
	const youtube = youtubeId(e.meta.url ?? "");
	const [playing, setPlaying] = useState(false);
	const url = safeUrl(e.meta.url ?? "");
	if (youtube && playing) {
		return (
			<iframe
				className="find-player"
				src={`https://www.youtube-nocookie.com/embed/${youtube}?autoplay=1`}
				title={nameOf(e)}
				allow="autoplay; fullscreen; picture-in-picture"
				referrerPolicy="strict-origin-when-cross-origin"
			/>
		);
	}
	if (media?.mime.startsWith("video/")) {
		return <Clip src={`/api/files/${media.id}`} controls />;
	}
	if (media) {
		const picture = <img src={`/api/files/${media.id}`} alt={e.extra || nameOf(e)} />;
		if (youtube) {
			return (
				<button type="button" className="poster" onClick={() => setPlaying(true)}>
					{picture}
					<span className="play" />
					<span className="unseen">Play</span>
				</button>
			);
		}
		return url ? (
			<a href={url} target="_blank" rel="noreferrer">
				{picture}
			</a>
		) : (
			picture
		);
	}
	if (e.extra) {
		return (
			<div className="find-words">
				<Markdown text={wordsOf(e.extra)} />
			</div>
		);
	}
	return <span className="face plain">{url ? hostOf(url) : kindOf(e).one}</span>;
}

function FindView({
	id,
	before,
	after,
	onGo,
	onClose,
}: {
	id: string;
	before?: string | undefined;
	after?: string | undefined;
	onGo: (id: string) => void;
	onClose: () => void;
}) {
	const ref = useRef<HTMLDialogElement>(null);
	const picker = useRef<HTMLInputElement>(null);
	const { data, error } = useApi<EntryPage>(`/entries/${id}`, true);
	const near = useApi<Array<Entry>>(data ? `/entries/${id}/related` : null);
	const [linking, setLinking] = useState(false);
	const [problem, setProblem] = useState("");
	const [copied, setCopied] = useState(false);
	useEffect(() => ref.current!.showModal(), []);
	useEffect(() => {
		const on = (e: KeyboardEvent) => {
			if ((e.target as Element).closest?.("input, textarea, video") || linking) {
				return;
			}
			const to = e.key === "ArrowLeft" ? before : e.key === "ArrowRight" ? after : undefined;
			if (to) {
				onGo(to);
			}
		};
		window.addEventListener("keydown", on);
		return () => window.removeEventListener("keydown", on);
	}, [before, after, onGo, linking]);
	const fail = (e: Error) => setProblem(e.message);
	const e = data?.entry;
	const kind = e && kindOf(e);
	const url = e && safeUrl(e.meta.url ?? "");
	const toCopy = e && (isWords(e) ? e.extra : e.meta.type === "skill" && url && installOf(url));
	return (
		<dialog
			ref={ref}
			className="find-view"
			aria-label={e ? nameOf(e) : KINDS.find.one}
			style={kind && ink(kind.color)}
			onClose={(event) => event.target === ref.current && onClose()}
			onClick={(event) => event.target === ref.current && ref.current.close()}
		>
			<div className="find-stage">{e && <Stage e={e} />}</div>
			<div className="find-side">
				<div className="row">
					<button type="button" disabled={!before} onClick={() => onGo(before!)}>
						{WORDS.previous}
					</button>
					<button type="button" disabled={!after} onClick={() => onGo(after!)}>
						{WORDS.next}
					</button>
					<span className="grow" />
					<button type="button" onClick={() => ref.current!.close()}>
						{WORDS.close}
					</button>
				</div>
				{(error || problem) && <p className="error">{error ?? problem}</p>}
				{e && kind && (
					<>
						<div>
							<Inline
								className="find-name"
								label={WORDS.name}
								value={e.title}
								onSave={(title) => patch(id, { title })}
							/>
							<p className="muted">
								{day(e.created_at)}
								{url && (
									<>
										{" · "}
										<a href={url} target="_blank" rel="noreferrer">
											{hostOf(url)} ↗
										</a>
									</>
								)}
							</p>
						</div>
						<div>
							<h3>{WORDS.whatILike}</h3>
							<Inline
								className="find-why"
								label={WORDS.whyLike}
								value={e.body}
								onSave={(body) => patch(id, { body })}
							/>
						</div>
						<Types
							value={kind.id as FindType}
							onPick={(type) => void patch(id, { meta: { type } }).catch(fail)}
						/>
						{Boolean(near.data?.length) && (
							<div>
								<h3>{WORDS.sameFeeling}</h3>
								<div className="same">
									{near.data!.map((n) => (
										<button
											key={n.id}
											type="button"
											aria-label={n.body || nameOf(n)}
											style={ink(kindOf(n).color)}
											onClick={() => onGo(n.id)}
										>
											<Face e={n} />
										</button>
									))}
								</div>
							</div>
						)}
						{data.links.length > 0 && (
							<div>
								<h3>{WORDS.linked}</h3>
								<ul className="links">
									{data.links.map((l) => (
										<li key={l.id}>
											<A href={pathOf(l)} className="link-row">
												{nameOf(l)}
											</A>
											<button type="button" onClick={() => void unlink(id, l.id).catch(fail)}>
												{WORDS.unlink}
											</button>
										</li>
									))}
								</ul>
							</div>
						)}
						<div className="find-tools">
							{toCopy && (
								<button
									type="button"
									onClick={() =>
										void navigator.clipboard.writeText(toCopy).then(() => setCopied(true), fail)
									}
								>
									{copied ? "Copied" : isWords(e) ? "Copy text" : WORDS.copyInstall}
								</button>
							)}
							<button type="button" onClick={() => setLinking(true)}>
								{WORDS.linkSomething}
							</button>
							{!isWords(e) && (
								<button type="button" onClick={() => picker.current!.click()}>
									{WORDS.changePicture}
								</button>
							)}
							<DeleteButton
								onDelete={() =>
									remove(id).then(() => {
										ref.current?.close();
									}, fail)
								}
							/>
							<input
								ref={picker}
								type="file"
								accept="image/*,video/*"
								hidden
								onChange={(event) => {
									const file = event.target.files?.[0];
									event.target.value = "";
									if (!file) {
										return;
									}
									void sizeOf(file)
										.then(async (size) => {
											await upload(id, "media", file, file.name);
											await patch(id, { meta: { size: size ?? undefined } });
										})
										.catch(fail);
								}}
							/>
						</div>
					</>
				)}
			</div>
			{linking && e && <LinkPicker entry={e} onClose={() => setLinking(false)} />}
		</dialog>
	);
}

function Types({
	value,
	onPick,
}: {
	value: FindType | undefined;
	onPick: (type: FindType) => void;
}) {
	return (
		<div className="types" role="group" aria-label="Ribbon">
			{FINDS.map((f) => (
				<button
					key={f.id}
					type="button"
					style={ink(f.color)}
					aria-pressed={value === f.id}
					onClick={() => onPick(f.id as FindType)}
				>
					{f.one}
				</button>
			))}
		</div>
	);
}

/** A picture's or video's width and height, or nothing if this browser can't open it. */
function sizeOf(file: File): Promise<[number, number] | null> {
	const src = URL.createObjectURL(file);
	return new Promise<[number, number] | null>((done) => {
		if (file.type.startsWith("video/")) {
			const video = document.createElement("video");
			video.onloadedmetadata = () => done([video.videoWidth, video.videoHeight]);
			video.onerror = () => done(null);
			video.src = src;
		} else {
			const img = new Image();
			img.onload = () => done([img.naturalWidth, img.naturalHeight]);
			img.onerror = () => done(null);
			img.src = src;
		}
	}).finally(() => URL.revokeObjectURL(src));
}

/** A skill file starts with settings, or at least a heading. */
const isSkill = (words: string) => /^\s*(?:---\n[\s\S]*?\bname:|# )/.test(words);

/** A skill file says its own name near the top. Otherwise its first line does. */
const nameIn = (words: string) =>
	(
		/^name:\s*["']?(.+?)["']?\s*$/m.exec(words.split("\n").slice(0, 12).join("\n"))?.[1] ??
		words
			.trim()
			.split("\n")[0]
			.replace(/^#+\s*/, "")
	).slice(0, 80);

function SaveFind({
	file: given,
	text: words = "",
	onClose,
	onSaved,
}: {
	file?: File;
	text?: string;
	onClose: () => void;
	onSaved: () => void;
}) {
	const ref = useRef<HTMLDialogElement>(null);
	const picker = useRef<HTMLInputElement>(null);
	const why = useRef<HTMLInputElement>(null);
	const [file, setFile] = useState<File | null>(null);
	const [text, setText] = useState(words);
	const [picked, setPicked] = useState<FindType | null>(null);
	const [busy, setBusy] = useState(false);
	const [error, setError] = useState("");
	const preview = useMemo(() => file && URL.createObjectURL(file), [file]);
	useEffect(() => () => void (preview && URL.revokeObjectURL(preview)), [preview]);
	const take = useCallback((f: File) => {
		if (/^(?:image\/(?!svg)|video\/)/.test(f.type)) {
			setFile(f);
			setError("");
			why.current?.focus();
		} else if (/^text\/|\.md$/.test(f.type || f.name)) {
			void f.text().then(setText);
		} else {
			setError(WORDS.notAFind);
		}
	}, []);
	useEffect(() => {
		ref.current!.showModal();
		if (given) {
			take(given);
		}
		if (given || words) {
			why.current?.focus();
		}
	}, [given, words, take]);
	const link = file ? undefined : (linkOfCommand(text) ?? oneUrl(text));
	// Nothing yet means the page itself has to be read first, which the server does.
	const auto: FindType | undefined = file
		? "inspiration"
		: link && URL.canParse(link)
			? typeOfLink(link)
			: isSkill(text)
				? "skill"
				: "random";
	const type = picked ?? auto;
	const ready = Boolean(file || text.trim());
	const save = async () => {
		const body = why.current!.value.trim();
		if (file) {
			const size = await sizeOf(file);
			await createWithFile(
				{ kind: "find", body, meta: { type: type!, ...(size && { size }) } },
				file,
				file.name,
			);
		} else if (link) {
			await create({ kind: "find", body, meta: { url: link, ...(type && { type }) } });
		} else {
			await create({
				kind: "find",
				title: isSkill(text) ? nameIn(text) : "",
				body,
				extra: text.trim(),
				meta: { type: type! },
			});
		}
	};
	return (
		<dialog
			ref={ref}
			className="save-find"
			aria-label={WORDS.saveFind}
			style={ink(FINDS.find((f) => f.id === type)?.color ?? "var(--line)")}
			onClose={onClose}
			onPaste={(e) => {
				const pasted = e.clipboardData.files[0];
				if (pasted) {
					e.preventDefault();
					take(pasted);
				}
			}}
		>
			<form
				onSubmit={(e) => {
					e.preventDefault();
					if (!ready || busy) {
						return;
					}
					setBusy(true);
					setError("");
					save().then(
						() => {
							changed();
							onSaved();
							ref.current?.close();
						},
						(error_: Error) => {
							setBusy(false);
							setError(error_.message);
						},
					);
				}}
			>
				<h2>{WORDS.saveFind}</h2>
				{file && preview ? (
					<div className="face">
						{file.type.startsWith("video/") ? <Clip src={preview} /> : <img src={preview} alt="" />}
					</div>
				) : (
					<>
						<textarea
							autoFocus={!words}
							aria-label={WORDS.findField}
							placeholder={WORDS.findField}
							rows={2}
							value={text}
							onChange={(e) => setText(e.target.value)}
						/>
						{!text && (
							<button type="button" className="choose" onClick={() => picker.current!.click()}>
								{WORDS.chooseFile}, or paste a screenshot
							</button>
						)}
					</>
				)}
				<input
					ref={picker}
					type="file"
					accept="image/*,video/*,.md"
					hidden
					onChange={(e) => e.target.files?.[0] && take(e.target.files[0])}
				/>
				{ready && <Types value={type} onPick={setPicked} />}
				{ready && !type && <p className="hint">{WORDS.sorts}</p>}
				<input ref={why} aria-label={WORDS.whyLike} placeholder={WORDS.whyLike} />
				{error && (
					<p className="error" role="alert">
						{error}
					</p>
				)}
				<div className="row">
					<span className="grow" />
					<button type="button" onClick={() => ref.current!.close()}>
						{WORDS.cancel}
					</button>
					<button type="submit" className="primary" disabled={!ready || busy}>
						{busy ? "Saving…" : WORDS.save}
					</button>
				</div>
			</form>
		</dialog>
	);
}
