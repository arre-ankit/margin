import { lazy, Suspense, useCallback, useEffect, useRef, useState } from "react";
import type { ReactNode } from "react";
import {
	create,
	createWithFile,
	fileUrl,
	link,
	patch,
	remove,
	unlink,
	upload,
	useApi,
} from "./api.ts";
import type { Anchor, Entry, EntryPage, Mark } from "./api.ts";
import { BookEdge } from "./book-edge.tsx";
import { Cover } from "./cover.tsx";
import { Leaf } from "./leaf.tsx";
import { MergeNotes } from "./merging.tsx";
import { A, go } from "./router.tsx";
import { againAt, day, isDue } from "./problems.ts";
import { Topics } from "./kept.tsx";
import { STAGES, WATCH, watchOf, WORDS } from "./words.ts";
import {
	Composer,
	DeleteButton,
	LinkPicker,
	LinkText,
	nameOf,
	pathOf,
	SnippetCard,
	clock,
} from "./snippets.tsx";

// The PDF engine is large, so it only loads when a PDF is opened.
const PdfReader = lazy(() => import("./pdf.tsx").then((m) => ({ default: m.PdfReader })));

export function EntryView({
	id,
	note,
	onPeek,
}: {
	id: string;
	note: string | null;
	onPeek: (id: string) => void;
}) {
	const { data, error } = useApi<EntryPage>(`/entries/${id}`, true);
	const book = data?.trail.find((t) => t.kind === "book");
	const [reading, setReading] = useState(false);
	const [wide, setWide] = useState(false);
	const [target, setTarget] = useState<{ anchor: Anchor; id?: string; key: number } | null>(null);
	const [focus, setFocus] = useState(note);
	/** The problem whose notes you asked to see, though it is time to solve it again. */
	const [shown, setShown] = useState("");
	const seek = useRef<(t: number) => void>(undefined);
	const now = useRef<() => number>(() => 0);

	const loaded = Boolean(data);
	useEffect(() => {
		setFocus(note);
		const anchor = data?.snippets.find((s) => s.id === note)?.meta.anchor;
		if (note && anchor) {
			setReading(true);
			setTarget({ anchor, id: note, key: Date.now() });
		}
		// Only when arriving at a note, not on every refresh of the data.
		// oxlint-disable-next-line react-hooks/exhaustive-deps
	}, [note, loaded]);

	const inkIds = useRef(new Map<number, string>());
	const onInk = useCallback(
		async (page: number, strokes: Entry["meta"]["strokes"], height: number) => {
			const known =
				inkIds.current.get(page) ??
				data?.snippets.find((s) => s.meta.type === "ink" && s.meta.anchor?.page === page)?.id;
			if (known && !strokes?.length) {
				inkIds.current.delete(page);
				await remove(known);
			} else if (known) {
				await patch(known, { meta: { strokes: strokes!, height } });
			} else if (strokes?.length) {
				const saved = await create({
					kind: "snippet",
					parent_id: id,
					meta: { type: "ink", anchor: { page }, strokes, height },
				});
				inkIds.current.set(page, saved.id);
			}
		},
		[data, id],
	);

	// Links from the apps don't know which side something is on.
	const isFind = data?.entry.kind === "find";
	useEffect(() => {
		if (isFind) {
			go(`/finds/${id}`, true);
		}
	}, [isFind, id]);

	if (error) {
		return <p className="error">{error}</p>;
	}
	if (!data || isFind) {
		return null;
	}
	const { entry, trail, chapters, snippets, links } = data;
	const own = fileUrl(entry, "pdf");
	const pdf = own ?? (book && fileUrl(book, "pdf"));
	const showPdf = Boolean(pdf) && reading;
	const showAnchor = (e: Entry) => {
		setReading(true);
		setTarget({ anchor: e.meta.anchor!, id: e.id, key: Date.now() });
	};
	const setWatch = (watch: string) => void patch(id, { meta: { watch } }).catch(() => {});
	const card = (s: Entry) => (
		<Leaf
			key={s.id}
			e={s}
			focused={focus === s.id}
			onAnchor={pdf ? showAnchor : undefined}
			onTime={entry.kind === "video" ? (t) => seek.current?.(t) : undefined}
		/>
	);
	const pane: ReactNode = showPdf ? (
		<Suspense fallback={<section className="reader" />}>
			<PdfReader
				url={pdf!}
				startPage={own ? 1 : entry.meta.startPage}
				chapter={own || entry.kind !== "chapter" ? undefined : entry.title}
				wide={wide}
				onWide={() => setWide(!wide)}
				onClose={() => setReading(false)}
				snippets={snippets}
				target={target}
				onMark={(mark) => setFocus(mark)}
				onInk={onInk}
				onQuote={async (text, anchor) => {
					const saved = await create({
						kind: "snippet",
						parent_id: id,
						extra: text,
						meta: { type: "quote", anchor },
					});
					setFocus(saved.id);
				}}
				onClip={async (image, anchor) => {
					const saved = await createWithFile(
						{ kind: "snippet", parent_id: id, meta: { type: "image", anchor } },
						image,
						`page-${anchor.page}.png`,
					);
					setFocus(saved.id);
				}}
			/>
		</Suspense>
	) : entry.kind === "video" && entry.meta.youtube ? (
		<Player
			id={entry.meta.youtube}
			title={entry.title}
			seek={seek}
			now={now}
			onPlay={() => watchOf(entry).id === "to" && setWatch("watching")}
			onEnd={() => watchOf(entry).id !== "done" && setWatch("done")}
		/>
	) : null;

	const isVideo = entry.kind === "video";
	const testing = entry.kind === "problem" && isDue(entry.tries) && shown !== id && !focus;
	const inOrder = [...snippets].sort(
		(a, b) =>
			(isVideo
				? (a.meta.t ?? 0) - (b.meta.t ?? 0)
				: (a.meta.anchor?.page ?? 1e6) - (b.meta.anchor?.page ?? 1e6)) ||
			a.created_at - b.created_at,
	);
	const shownNotes =
		entry.kind === "problem"
			? STAGES.flatMap((stage) => snippets.filter((s) => (s.meta.stage ?? "notes") === stage.id))
			: inOrder;
	const write = (
		<Composer
			parentId={id}
			meta={() => {
				const t = Math.floor(now.current());
				return isVideo && t > 0 ? { t } : {};
			}}
			onAdded={(added) => setFocus(added.id)}
		/>
	);
	return (
		<div
			className={`entry ${pane ? (isVideo ? "split" : wide ? "with-pdf wide" : "with-pdf") : ""}`}
		>
			{pane && isVideo && <div className="pane pane-video">{pane}</div>}
			<div className="notes">
				<Heading
					entry={entry}
					trail={trail}
					count={snippets.length}
					testing={testing}
					ownPdf={Boolean(own)}
					reading={showPdf}
					onRead={pdf && entry.kind !== "book" ? () => setReading(!reading) : undefined}
				/>
				{entry.kind === "book" && <BookEdge chapters={chapters} />}
				{entry.kind === "book" && (
					<Chapters
						book={entry}
						chapters={chapters}
						reading={reading}
						onRead={() => setReading(!reading)}
					/>
				)}
				{entry.kind === "problem" && <ProblemTop key={id} entry={entry} />}
				<MergeNotes key={id} notes={shownNotes} onMerged={setFocus}>
					{entry.kind === "problem" ? (
						STAGES.filter((stage) => !testing || stage.id === "first").map((stage) => (
							<section key={stage.id} className="stage-block">
								<h2>{testing ? WORDS.timeAgain : stage.label}</h2>
								{testing && (
									<p className="muted inset">
										{WORDS.hiddenNotes}{" "}
										<button type="button" className="text" onClick={() => setShown(id)}>
											{WORDS.showNotes}
										</button>
									</p>
								)}
								{(testing ? [] : snippets)
									.filter((s) => (s.meta.stage ?? "notes") === stage.id)
									.map(card)}
								<Composer
									parentId={id}
									start={stage.code ? "code" : "text"}
									placeholder={stage.hint}
									meta={() => ({ stage: stage.id })}
									results={stage.id === "first"}
								/>
							</section>
						))
					) : (
						<section>
							{entry.kind === "book" && <h2>Notes on the whole book</h2>}
							{/* While a video plays you write as you go, so writing comes first there. */}
							{isVideo && write}
							{entry.meta.chapters?.length ? (
								<Outline
									marks={entry.meta.chapters}
									notes={inOrder}
									card={card}
									onTime={(t) => seek.current?.(t)}
								/>
							) : (
								<div className="sheet">{inOrder.map(card)}</div>
							)}
							{!isVideo && write}
						</section>
					)}
				</MergeNotes>
				{entry.kind === "chapter" && book && <Turn book={book.id} here={id} />}
				<Connections entry={entry} links={links} onPeek={onPeek} />
			</div>
			{pane && !isVideo && <div className="pane pane-pdf">{pane}</div>}
		</div>
	);
}

/** A video's own chapters, each with the notes you wrote during it. */
function Outline({
	marks,
	notes,
	card,
	onTime,
}: {
	marks: Array<Mark>;
	notes: Array<Entry>;
	card: (e: Entry) => ReactNode;
	onTime: (t: number) => void;
}) {
	const during = (from: number, to: number) =>
		notes.filter((n) => (n.meta.t ?? -1) >= from && (n.meta.t ?? -1) < to);
	return (
		<>
			<div className="sheet">{during(-Infinity, marks[0].t).map(card)}</div>
			<ol className="outline">
				{marks.map((m, i) => (
					<li key={m.t}>
						<button type="button" onClick={() => onTime(m.t)}>
							<small>{clock(m.t)}</small>
							<span>{m.title}</span>
						</button>
						<div className="sheet">{during(m.t, marks[i + 1]?.t ?? Infinity).map(card)}</div>
					</li>
				))}
			</ol>
		</>
	);
}

/** An example to go by, and the trick, covered until you ask for it. */
function ProblemTop({ entry }: { entry: Entry }) {
	const { trick = "", example } = entry.meta;
	const [open, setOpen] = useState(false);
	const [editing, setEditing] = useState(false);
	const [text, setText] = useState(trick);
	const [error, setError] = useState("");
	return (
		<>
			{example && (
				<section className="stage-block">
					<h2>{WORDS.example}</h2>
					<pre className="example inset">{example}</pre>
				</section>
			)}
			<section className="stage-block">
				<h2>{WORDS.trick}</h2>
				{editing || !trick ? (
					<form
						className="row inset"
						onSubmit={(e) => {
							e.preventDefault();
							patch(entry.id, { meta: { trick: text.trim() } }).then(
								() => {
									setEditing(false);
									setOpen(true);
								},
								(x: Error) => setError(x.message),
							);
						}}
					>
						<input
							className="grow"
							aria-label={WORDS.trick}
							placeholder={WORDS.trickHint}
							maxLength={300}
							autoFocus={editing}
							value={text}
							onChange={(e) => setText(e.target.value)}
						/>
						{text.trim() !== trick && (
							<button type="submit" className="primary">
								{WORDS.save}
							</button>
						)}
						{editing && (
							<button type="button" onClick={() => setEditing(false)}>
								{WORDS.cancel}
							</button>
						)}
					</form>
				) : open ? (
					<>
						<p className="trick inset">{trick}</p>
						<div className="row trick-actions inset">
							<button type="button" onClick={() => setOpen(false)}>
								{WORDS.hideTrick}
							</button>
							<button
								type="button"
								onClick={() => {
									setText(trick);
									setEditing(true);
								}}
							>
								{WORDS.edit}
							</button>
						</div>
					</>
				) : (
					<div className="inset">
						<button type="button" className="covered" onClick={() => setOpen(true)}>
							{WORDS.showTrick}
						</button>
					</div>
				)}
				{error && <p className="error">{error}</p>}
			</section>
		</>
	);
}

/** The chapters either side, so you can keep going without returning to the book. */
function Turn({ book, here }: { book: string; here: string }) {
	const { data } = useApi<Entry[]>(`/entries?parent=${book}&kind=chapter`);
	const all = [...(data ?? [])].sort((a, b) => a.position - b.position);
	const at = all.findIndex((c) => c.id === here);
	const [before, after] = [all[at - 1], all[at + 1]];
	if (at < 0 || all.length < 2) {
		return null;
	}
	return (
		<nav className="turn" aria-label="Chapters">
			{before ? <A href={pathOf(before)}>← {nameOf(before)}</A> : <span />}
			<small>
				{at + 1} of {all.length}
			</small>
			{after ? <A href={pathOf(after)}>{nameOf(after)} →</A> : <span />}
		</nav>
	);
}

function Heading({
	entry,
	trail,
	count,
	testing,
	ownPdf,
	reading,
	onRead,
}: {
	entry: Entry;
	trail: Array<Entry>;
	count: number;
	testing: boolean;
	ownPdf: boolean;
	reading: boolean;
	onRead: (() => void) | undefined;
}) {
	const [editing, setEditing] = useState(false);
	const [error, setError] = useState("");
	const topics = useApi<Array<{ name: string }>>(editing ? "/topics" : null);
	const top = !entry.parent_id;
	// Pages and books show their topics under the name, where you can change them.
	const tagged = entry.kind === "note" || entry.kind === "book";
	const again = againAt(entry.tries ?? []);
	return (
		<header className={`heading ${entry.kind === "book" ? "heading-book" : ""}`}>
			{entry.kind === "book" && <Cover e={entry} />}
			<div>
				<p className="trail">
					{trail.map((t) => (
						<A key={t.id} href={pathOf(t)}>
							{nameOf(t)}
						</A>
					))}
					{top && !tagged && entry.topic && (
						<A href={`/t/${encodeURIComponent(entry.topic)}`}>{entry.topic}</A>
					)}
				</p>
				{editing ? (
					<form
						className="edit-heading"
						onSubmit={(e) => {
							e.preventDefault();
							const form = new FormData(e.currentTarget);
							const page = Number(form.get("page"));
							patch(entry.id, {
								title: String(form.get("title")),
								...(top && !tagged && { topic: String(form.get("topic")) }),
								...(entry.kind === "chapter" &&
									page > 0 && { meta: { startPage: Math.floor(page) } }),
							}).then(
								() => setEditing(false),
								(error_: Error) => setError(error_.message),
							);
						}}
					>
						<label>
							{WORDS.name}
							<input name="title" defaultValue={entry.title} required autoFocus />
						</label>
						{top && !tagged && (
							<label>
								{WORDS.topic}
								<input name="topic" list="edit-topics" defaultValue={entry.topic ?? ""} />
								<datalist id="edit-topics">
									{topics.data?.map((t) => (
										<option key={t.name} value={t.name} />
									))}
								</datalist>
							</label>
						)}
						{entry.kind === "chapter" && (
							<label>
								Starts on page of the book’s PDF
								<input
									name="page"
									type="number"
									min={1}
									defaultValue={entry.meta.startPage ?? ""}
								/>
							</label>
						)}
						{entry.kind === "chapter" && onRead && <PdfControl entry={entry} inherited={!ownPdf} />}
						{error && <p className="error">{error}</p>}
						<div className="row">
							<DeleteButton
								label={WORDS.delete}
								onDelete={() =>
									remove(entry.id).then(
										() => go(entry.parent_id ? `/e/${entry.parent_id}` : "/", true),
										(error_: Error) => setError(error_.message),
									)
								}
							/>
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
					<>
						<h1>{nameOf(entry)}</h1>
						<div className="row byline">
							{entry.meta.author && <span>{entry.meta.author}</span>}
							{entry.meta.length && <span>{clock(entry.meta.length)}</span>}
							{entry.meta.published && <span>{entry.meta.published.slice(0, 4)}</span>}
							{entry.meta.number && <span>{entry.meta.number}</span>}
							{entry.meta.difficulty && <span>{entry.meta.difficulty}</span>}
							{/* The patterns give the answer away, so they stay out of sight while you test yourself. */}
							{!testing && entry.meta.patterns && (
								<span className="patterns">{entry.meta.patterns.join(", ")}</span>
							)}
							{again && !isDue(entry.tries) && (
								<span>
									{WORDS.solveAgain} {day(again)}
								</span>
							)}
							{entry.meta.url && /^https?:/.test(entry.meta.url) && (
								<a href={entry.meta.url} target="_blank" rel="noreferrer">
									Open original ↗
								</a>
							)}
							{entry.kind !== "book" && count > 0 && (
								<span>
									{count} {count === 1 ? "note" : "notes"}
								</span>
							)}
							<button type="button" onClick={() => setEditing(true)}>
								{WORDS.edit}
							</button>
							<span className="grow" />
							{onRead
								? !reading && (
										<button
											type="button"
											className="pdf-toggle"
											aria-expanded={false}
											onClick={onRead}
										>
											{WORDS.openPdf}
										</button>
									)
								: entry.kind === "chapter" && <PdfControl entry={entry} />}
						</div>
						{tagged && <Topics entry={entry} />}
						{entry.kind === "video" && (
							<div className="segmented watch" role="group" aria-label="Watching">
								{WATCH.map((w) => (
									<button
										key={w.id}
										type="button"
										aria-pressed={watchOf(entry).id === w.id}
										onClick={() =>
											void patch(entry.id, { meta: { watch: w.id } }).catch((x: Error) =>
												setError(x.message),
											)
										}
									>
										{w.label}
									</button>
								))}
							</div>
						)}
						{!editing && error && <p className="error">{error}</p>}
					</>
				)}
			</div>
		</header>
	);
}

type Found = Array<{ title: string; startPage: number }>;

/** Attach or replace the PDF of a book or a chapter. */
function PdfControl({ entry, inherited = false }: { entry: Entry; inherited?: boolean }) {
	const input = useRef<HTMLInputElement>(null);
	const [status, setStatus] = useState("");
	const [error, setError] = useState("");
	const has = entry.files.some((f) => f.role === "pdf");
	const attach = async (file: File) => {
		setError("");
		if (file.size > 100 * 1024 * 1024) {
			throw new Error("PDFs can be up to 100 MB. Try splitting or compressing it.");
		}
		setStatus("Uploading the PDF…");
		await upload(entry.id, "pdf", new Blob([file], { type: "application/pdf" }), file.name);
		if (entry.kind === "book") {
			setStatus("Making a cover…");
			// The PDF is already saved, so a failed cover isn't worth an error.
			try {
				const { openPdf, coverOf } = await import("./pdf.tsx");
				const task = openPdf({ data: await file.arrayBuffer() });
				const cover = await coverOf(await task.promise);
				if (cover) {
					await upload(entry.id, "media", cover, "cover.jpg");
				}
				await task.destroy();
			} catch {
				// Leave the typed cover in place.
			}
		}
	};
	return (
		<div className="pdf-control">
			<button type="button" disabled={Boolean(status)} onClick={() => input.current!.click()}>
				{status ||
					(has ? "Replace PDF" : inherited ? "Use a separate PDF for this chapter" : "Attach PDF")}
			</button>
			<input
				ref={input}
				type="file"
				accept="application/pdf,.pdf"
				hidden
				onChange={(e) => {
					const file = e.target.files?.[0];
					e.target.value = "";
					if (file) {
						attach(file)
							.catch((x: Error) => setError(x.message))
							.finally(() => setStatus(""));
					}
				}}
			/>
			{error && <p className="error">{error}</p>}
		</div>
	);
}

function Chapters({
	book,
	chapters,
	reading,
	onRead,
}: {
	book: Entry;
	chapters: Array<Entry>;
	reading: boolean;
	onRead: () => void;
}) {
	const [title, setTitle] = useState("");
	const [error, setError] = useState("");
	const [found, setFound] = useState<Found>([]);
	const [busy, setBusy] = useState(false);
	const pdf = fileUrl(book, "pdf");
	const none = chapters.length === 0;
	useEffect(() => {
		setFound([]);
		if (!pdf || !none) {
			return;
		}
		let live = true;
		void (async () => {
			const { openPdf, chaptersOf } = await import("./pdf.tsx");
			const task = openPdf({ url: pdf });
			try {
				const list = await chaptersOf(await task.promise);
				if (live) {
					setFound(list);
				}
			} finally {
				await task.destroy();
			}
		})().catch(() => {});
		return () => {
			live = false;
		};
	}, [pdf, none]);
	const add = (t: string, position: number, startPage?: number) =>
		create({
			kind: "chapter",
			parent_id: book.id,
			title: t,
			position,
			meta: startPage ? { startPage } : {},
		});
	return (
		<section className="chapters">
			<div className="row wrap">
				<h2 className="grow">Chapters</h2>
				{pdf && (
					<button type="button" aria-pressed={reading} onClick={onRead}>
						{reading ? WORDS.closePdf : WORDS.openPdf}
					</button>
				)}
				<PdfControl entry={book} />
			</div>
			{found.length > 0 && none && (
				<p className="offer">
					This PDF lists {found.length} chapters.{" "}
					<button
						type="button"
						disabled={busy}
						onClick={() => {
							setBusy(true);
							(async () => {
								for (const [i, f] of found.entries()) {
									await add(f.title, i + 1, f.startPage);
								}
							})()
								.catch((error_: Error) => setError(error_.message))
								.finally(() => setBusy(false));
						}}
					>
						{busy ? "Adding…" : "Add them all"}
					</button>
				</p>
			)}
			<ol>
				{chapters.map((c) => (
					<li key={c.id}>
						<A href={pathOf(c)}>
							<span className="grow">{nameOf(c)}</span>
							<small>
								{[
									c.snippets && `${c.snippets} ${c.snippets === 1 ? "note" : "notes"}`,
									c.meta.startPage && `p. ${c.meta.startPage}`,
								]
									.filter(Boolean)
									.join(" · ")}
							</small>
						</A>
					</li>
				))}
			</ol>
			<form
				className="row"
				onSubmit={(e) => {
					e.preventDefault();
					if (!title.trim()) {
						return;
					}
					add(title, chapters.length + 1).then(
						() => setTitle(""),
						(error_: Error) => setError(error_.message),
					);
				}}
			>
				<input
					className="grow"
					aria-label="New chapter"
					placeholder={WORDS.addChapter}
					value={title}
					onChange={(e) => setTitle(e.target.value)}
				/>
				{title && (
					<button type="submit" className="primary">
						Add
					</button>
				)}
			</form>
			{error && <p className="error">{error}</p>}
		</section>
	);
}

function Connections({
	entry,
	links,
	onPeek,
}: {
	entry: Entry;
	links: Array<Entry>;
	onPeek: (id: string) => void;
}) {
	const [picking, setPicking] = useState(false);
	const [error, setError] = useState("");
	const related = useApi<Array<Entry>>(`/entries/${entry.id}/related`);
	const fail = (x: Error) => setError(x.message);
	const row = (e: Entry, action: ReactNode) => (
		<li key={e.id}>
			<A className="link-row" href={pathOf(e)}>
				<LinkText e={e} />
			</A>
			<button
				type="button"
				onClick={() => onPeek(e.kind === "snippet" && e.parent_id ? e.parent_id : e.id)}
			>
				Read beside
			</button>
			{action}
		</li>
	);
	return (
		<section className="connections">
			<div className="row">
				<h2 className="grow">{WORDS.linked}</h2>
				<button type="button" onClick={() => setPicking(true)}>
					{WORDS.linkSomething}
				</button>
			</div>
			<ul className="links">
				{links.map((e) =>
					row(
						e,
						<button type="button" onClick={() => void unlink(e.via ?? entry.id, e.id).catch(fail)}>
							{WORDS.unlink}
						</button>,
					),
				)}
			</ul>
			{links.length === 0 && <p className="muted">{WORDS.nothingLinked}</p>}
			{related.data && related.data.length > 0 && (
				<>
					<h3>{WORDS.related}</h3>
					<ul className="links related">
						{related.data.map((e) =>
							row(
								e,
								<button type="button" onClick={() => void link(entry.id, e.id).catch(fail)}>
									{WORDS.link}
								</button>,
							),
						)}
					</ul>
				</>
			)}
			{error && <p className="error">{error}</p>}
			{picking && <LinkPicker entry={entry} onClose={() => setPicking(false)} />}
		</section>
	);
}

/** A linked entry opened next to the one you're working in. */
export function Peek({ id, onClose }: { id: string; onClose: () => void }) {
	const { data, error } = useApi<EntryPage>(`/entries/${id}`, true);
	return (
		<aside className="peek" aria-label="Reading beside">
			<div className="row">
				<span className="grow" />
				{data && (
					<A className="button" href={pathOf(data.entry)}>
						Go there
					</A>
				)}
				<button type="button" onClick={onClose}>
					Close
				</button>
			</div>
			{error && <p className="error">{error}</p>}
			{data && (
				<>
					<p className="trail">
						{data.trail.map((t) => (
							<span key={t.id}>{nameOf(t)}</span>
						))}
					</p>
					<h2>{nameOf(data.entry)}</h2>
					{data.entry.kind === "snippet" && <SnippetCard e={data.entry} />}
					{data.chapters.length > 0 && (
						<ul className="links">
							{data.chapters.map((c) => (
								<li key={c.id}>
									<A className="link-row" href={pathOf(c)}>
										<LinkText e={c} />
									</A>
								</li>
							))}
						</ul>
					)}
					<div className="stack">
						{data.snippets.map((s) => (
							<SnippetCard key={s.id} e={s} origin={Boolean(s.meta.anchor)} />
						))}
					</div>
					{!data.snippets.length && data.entry.kind !== "snippet" && (
						<p className="muted">No notes yet.</p>
					)}
				</>
			)}
		</aside>
	);
}

type YT = {
	Player: new (
		el: HTMLElement,
		o: {
			videoId: string;
			host: string;
			playerVars: Record<string, number>;
			events: { onStateChange: (e: { data: number }) => void };
		},
	) => {
		getCurrentTime?: () => number;
		seekTo?: (t: number, ahead: boolean) => void;
		playVideo?: () => void;
		destroy: () => void;
	};
};
declare global {
	interface Window {
		YT?: YT;
		onYouTubeIframeAPIReady?: () => void;
	}
}
let loading: Promise<YT> | undefined;
const loadYouTube = () =>
	(loading ??= new Promise<YT>((ok, no) => {
		window.onYouTubeIframeAPIReady = () => ok(window.YT!);
		const script = document.createElement("script");
		script.src = "https://www.youtube.com/iframe_api";
		script.onerror = () => {
			loading = undefined;
			no(new Error("YouTube didn't load."));
		};
		document.head.append(script);
	}));

function Player({
	id,
	title,
	seek,
	now,
	onPlay,
	onEnd,
}: {
	id: string;
	title: string;
	onPlay: () => void;
	onEnd: () => void;
	seek: React.RefObject<((t: number) => void) | undefined>;
	now: React.RefObject<() => number>;
}) {
	const holder = useRef<HTMLDivElement>(null);
	const [time, setTime] = useState(0);
	const [error, setError] = useState("");
	const on = useRef({ onPlay, onEnd });
	on.current = { onPlay, onEnd };
	useEffect(() => {
		let player: InstanceType<YT["Player"]> | undefined;
		let live = true;
		const el = document.createElement("div");
		holder.current!.replaceChildren(el);
		loadYouTube().then(
			(YT) => {
				if (!live) {
					return;
				}
				player = new YT.Player(el, {
					videoId: id,
					host: "https://www.youtube-nocookie.com",
					playerVars: { rel: 0 },
					events: {
						// YouTube's numbers: 1 is playing, 0 is finished.
						onStateChange: ({ data }) => {
							if (data === 1) {
								on.current.onPlay();
							} else if (data === 0) {
								on.current.onEnd();
							}
						},
					},
				});
				now.current = () => player?.getCurrentTime?.() ?? 0;
				seek.current = (t) => {
					player?.seekTo?.(t, true);
					player?.playVideo?.();
				};
			},
			(error_: Error) => setError(error_.message),
		);
		const tick = setInterval(() => setTime(now.current()), 1000);
		return () => {
			live = false;
			clearInterval(tick);
			player?.destroy();
			now.current = () => 0;
		};
	}, [id, now, seek]);
	return (
		<section aria-label={title}>
			<div ref={holder} className="player" />
			<p className="muted">
				{error ||
					(time >= 1
						? `Notes you save now are marked ${clock(time)}.`
						: "Play it, and your notes keep the time.")}
			</p>
		</section>
	);
}
