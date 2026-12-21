import { useEffect, useRef, useState } from "react";
import { api, create, useApi } from "./api.ts";
import type { Entry, Kind } from "./api.ts";
import { BookFields } from "./book-search.tsx";
import { chapterLines } from "./chapters.ts";
import { EntryView, Peek } from "./entry.tsx";
import { A, go, useUrl } from "./router.tsx";
import { Trash } from "./trash.tsx";
import { METHOD, openWithPasskey, passkeysWork, SecurityDialog } from "./security.tsx";
import {
	Composer,
	createFromUrl,
	KIND_LABEL,
	Markdown,
	nameOf,
	pathOf,
	SnippetCard,
} from "./snippets.tsx";

type LockReason = { code: string; error: string; passkeys?: boolean };
type Topic = { name: string; count: number };
const SHELVES: Array<{ path: string; kind: Kind; label: string; empty: string }> = [
	{
		path: "/books",
		kind: "book",
		label: "Books",
		empty: "Add the book you're reading, then its chapters and PDF.",
	},
	{
		path: "/videos",
		kind: "video",
		label: "Videos",
		empty: "Paste a YouTube link to take notes beside the video.",
	},
	{
		path: "/problems",
		kind: "problem",
		label: "Problems",
		empty: "Paste a LeetCode link to record your first try, your thinking and the solution.",
	},
	{
		path: "/pages",
		kind: "note",
		label: "Pages",
		empty: "A page can be about anything: an idea, a course, an article, a company.",
	},
];

export function App() {
	const url = useUrl();
	const [locked, setLocked] = useState<LockReason | null>(null);
	const [ai, setAi] = useState(false);
	const [hasLock, setHasLock] = useState(false);
	const [security, setSecurity] = useState(false);
	const [ready, setReady] = useState(false);
	const [adding, setAdding] = useState<Kind | null>(null);
	const [peek, setPeek] = useState<string | null>(null);
	useEffect(() => {
		const on = (e: Event) => setLocked((e as CustomEvent<LockReason>).detail);
		window.addEventListener("locked", on);
		return () => window.removeEventListener("locked", on);
	}, []);
	// Ask again only when the lock opens. Asking while locked would answer "locked" forever.
	const open = locked === null;
	useEffect(() => {
		if (!open) {
			return;
		}
		api<{ ai: boolean; locked: boolean }>("/session").then(
			(s) => {
				setAi(s.ai);
				setHasLock(s.locked);
				setReady(true);
			},
			() => setReady(true),
		);
	}, [open]);
	useEffect(() => setPeek(null), [url.pathname]);

	if (locked) {
		return (
			<Lock
				reason={locked}
				onOpen={(offerPasskey) => {
					setSecurity(offerPasskey);
					setLocked(null);
				}}
			/>
		);
	}
	if (!ready) {
		return null;
	}
	const path = url.pathname;
	const shelf = SHELVES.find((s) => s.path === path);
	const id = /^\/e\/([\w-]+)$/.exec(path)?.[1];
	const topic = path.startsWith("/t/") ? decodeURIComponent(path.slice(3)) : null;
	return (
		<>
			<header className="top">
				<A href="/" className="wordmark">
					{import.meta.env.DEV ? "Margin Local" : "Margin"}
				</A>
				<nav aria-label="Main">
					<A href="/" aria-current={path === "/" || topic ? "page" : undefined}>
						Everything
					</A>
					{SHELVES.map((s) => (
						<A key={s.path} href={s.path} aria-current={shelf === s ? "page" : undefined}>
							{s.label}
						</A>
					))}
				</nav>
				<A href="/trash" className="button" aria-current={path === "/trash" ? "page" : undefined}>
					Trash
				</A>
				{hasLock && (
					<button type="button" onClick={() => setSecurity(true)}>
						Security
					</button>
				)}
				<button type="button" className="primary" onClick={() => setAdding(shelf?.kind ?? "book")}>
					Add
				</button>
			</header>
			<div className={peek ? "stage with-peek" : "stage"}>
				<main>
					{id ? (
						<EntryView key={id} id={id} note={url.searchParams.get("note")} onPeek={setPeek} />
					) : path === "/trash" ? (
						<Trash />
					) : shelf ? (
						<Shelf key={path} {...shelf} onAdd={() => setAdding(shelf.kind)} />
					) : (
						<Everything key={path} topic={topic} ai={ai} q={url.searchParams.get("q") ?? ""} />
					)}
				</main>
				{peek && <Peek key={peek} id={peek} onClose={() => setPeek(null)} />}
			</div>
			{security && <SecurityDialog onClose={() => setSecurity(false)} />}
			{adding && <AddDialog kind={adding} topic={topic} onClose={() => setAdding(null)} />}
		</>
	);
}

function Lock({ reason, onOpen }: { reason: LockReason; onOpen: (offerPasskey: boolean) => void }) {
	const [error, setError] = useState("");
	const quick = Boolean(reason.passkeys) && passkeysWork;
	return (
		<main className="lock">
			<h1>Margin</h1>
			{reason.code === "unset" ? (
				<p>{reason.error}</p>
			) : (
				<form
					onSubmit={(e) => {
						e.preventDefault();
						const passcode = new FormData(e.currentTarget).get("passcode");
						api("/login", "POST", { passcode }).then(
							// The first time in, offer to set up Face ID.
							() => onOpen(passkeysWork && !reason.passkeys),
							(error_: Error) => setError(error_.message),
						);
					}}
				>
					{quick && (
						<button
							type="button"
							className="primary"
							onClick={() => {
								setError("");
								openWithPasskey().then(
									() => onOpen(false),
									(error_: Error) => setError(error_.message),
								);
							}}
						>
							Open with {METHOD}
						</button>
					)}
					<input
						type="password"
						name="passcode"
						autoComplete="current-password"
						aria-label="Passcode"
						placeholder="Passcode"
						autoFocus={!quick}
						required
					/>
					<button type="submit" className={quick ? "" : "primary"}>
						{quick ? "Use passcode" : "Open"}
					</button>
					{error && (
						<p className="error" role="alert">
							{error}
						</p>
					)}
				</form>
			)}
		</main>
	);
}

export function EntryTile({ e }: { e: Entry }) {
	const cover = e.files.find((f) => f.role === "media");
	return (
		<A href={pathOf(e)} className={`card tile tile-${e.kind}`}>
			{e.kind === "book" &&
				(cover || e.meta.cover ? (
					<img
						src={
							cover
								? `/api/files/${cover.id}`
								: `https://covers.openlibrary.org/b/id/${Number(e.meta.cover)}-L.jpg`
						}
						alt=""
						loading="lazy"
					/>
				) : (
					<span className="plain-cover" aria-hidden="true">
						{e.title}
					</span>
				))}
			{e.kind === "video" && e.meta.youtube && (
				<img src={`https://i.ytimg.com/vi/${e.meta.youtube}/mqdefault.jpg`} alt="" loading="lazy" />
			)}
			<span className="tile-text">
				<strong>{nameOf(e)}</strong>
				<small>
					{[
						e.meta.author || KIND_LABEL[e.kind],
						e.topic,
						e.snippets && `${e.snippets} ${e.snippets === 1 ? "note" : "notes"}`,
					]
						.filter(Boolean)
						.join(" · ")}
				</small>
			</span>
		</A>
	);
}

function useColumns(): number {
	const count = () => Math.max(1, Math.min(5, Math.floor((window.innerWidth - 32) / 290)));
	const [n, setN] = useState(count);
	useEffect(() => {
		const on = () => setN(count());
		window.addEventListener("resize", on);
		return () => window.removeEventListener("resize", on);
	}, []);
	return n;
}

function Wall({ items, first }: { items: Array<Entry>; first?: React.ReactNode }) {
	const n = useColumns();
	const offset = first ? 1 : 0;
	return (
		<div className="wall" style={{ gridTemplateColumns: `repeat(${n}, minmax(0, 1fr))` }}>
			{Array.from({ length: n }, (_, col) => (
				<div key={col} className="column">
					{col === 0 && first}
					{items
						.filter((_, i) => (i + offset) % n === col)
						.map((e) =>
							e.kind === "snippet" ? (
								<SnippetCard key={e.id} e={e} origin />
							) : (
								<EntryTile key={e.id} e={e} />
							),
						)}
				</div>
			))}
		</div>
	);
}

function Everything({ topic, ai, q }: { topic: string | null; ai: boolean; q: string }) {
	const [text, setText] = useState(q);
	const topics = useApi<Array<Topic>>("/topics");
	const list = useApi<Array<Entry>>(
		topic ? `/entries?topic=${encodeURIComponent(topic)}` : "/entries",
	);
	const found = useApi<Array<Entry>>(q ? `/search?q=${encodeURIComponent(q)}` : null);
	const [older, setOlder] = useState<Array<Entry>>([]);
	const [reply, setReply] = useState<{
		answer?: string;
		sources?: Array<Entry>;
		error?: string;
		busy?: boolean;
	}>({});
	const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
	useEffect(() => () => clearTimeout(timer.current), []);
	const here = topic ? `/t/${encodeURIComponent(topic)}` : "/";

	const recent = list.data ?? [];
	const all = [...recent, ...older.filter((o) => !recent.some((r) => r.id === o.id))];
	const items = q
		? (found.data ?? []).filter((e) => !topic || e.topic === topic)
		: all.filter((e) => e.kind !== "chapter");
	const error = q ? found.error : list.error;
	return (
		<>
			<div className="search">
				<input
					type="search"
					aria-label="Search"
					placeholder={topic ? `Search ${topic}` : "Search everything"}
					value={text}
					onChange={(e) => {
						const value = e.target.value;
						setText(value);
						setReply({});
						clearTimeout(timer.current);
						timer.current = setTimeout(
							() => go(value.trim() ? `${here}?q=${encodeURIComponent(value.trim())}` : here, true),
							200,
						);
					}}
				/>
				{ai && q && (
					<button
						type="button"
						disabled={reply.busy}
						onClick={() => {
							setReply({ busy: true });
							api<{ answer: string; sources: Array<Entry> }>("/ask", "POST", { question: q }).then(
								setReply,
								(error_: Error) => setReply({ error: error_.message }),
							);
						}}
					>
						{reply.busy ? "Reading your notes…" : "Ask my notes"}
					</button>
				)}
			</div>
			<nav className="topics" aria-label="Topics">
				{topics.data?.map((t) => (
					<A
						key={t.name}
						href={t.name === topic ? "/" : `/t/${encodeURIComponent(t.name)}`}
						aria-current={t.name === topic ? "page" : undefined}
					>
						{t.name}
						{t.count > 0 && <small>{t.count}</small>}
					</A>
				))}
			</nav>
			{reply.error && <p className="error">{reply.error}</p>}
			{reply.answer && (
				<section className="answer" aria-live="polite">
					<Markdown text={reply.answer} />
					<ol>
						{reply.sources?.map((s) => (
							<li key={s.id}>
								<A href={pathOf(s)}>{nameOf(s)}</A>
							</li>
						))}
					</ol>
				</section>
			)}
			{error && <p className="error">{error}</p>}
			{q && found.data && !items.length && <p className="muted">Nothing matches “{q}”.</p>}
			<Wall
				items={items}
				first={
					q ? undefined : (
						<div className="card new-note">
							<Composer topic={topic} placeholder="Add a thought, or paste a link or picture" />
						</div>
					)
				}
			/>
			{!q && recent.length >= 200 && (
				<button
					type="button"
					className="more"
					onClick={() =>
						void api<Array<Entry>>(
							`/entries?before=${all.at(-1)!.created_at}${topic ? `&topic=${encodeURIComponent(topic)}` : ""}`,
						).then((more) => setOlder([...older, ...more]))
					}
				>
					Show older
				</button>
			)}
		</>
	);
}

function Shelf({
	kind,
	label,
	empty,
	onAdd,
}: {
	kind: Kind;
	label: string;
	empty: string;
	onAdd: () => void;
}) {
	const { data, error } = useApi<Array<Entry>>(`/entries?kind=${kind}`);
	const groups = Map.groupBy(data ?? [], (e) => e.topic ?? "No topic");
	return (
		<>
			<h1>{label}</h1>
			{error && <p className="error">{error}</p>}
			{data?.length === 0 && (
				<div className="empty">
					<p>{empty}</p>
					<button type="button" className="primary" onClick={onAdd}>
						Add a {KIND_LABEL[kind].toLowerCase()}
					</button>
				</div>
			)}
			{[...groups].map(([topic, items]) => (
				<section key={topic}>
					<h2>{topic}</h2>
					<div className={`shelf shelf-${kind}`}>
						{items.map((e) => (
							<EntryTile key={e.id} e={e} />
						))}
					</div>
				</section>
			))}
		</>
	);
}

function AddDialog({
	kind: initial,
	topic,
	onClose,
}: {
	kind: Kind;
	topic: string | null;
	onClose: () => void;
}) {
	const ref = useRef<HTMLDialogElement>(null);
	const [kind, setKind] = useState(initial);
	const [busy, setBusy] = useState(false);
	const [error, setError] = useState("");
	const topics = useApi<Array<Topic>>("/topics");
	useEffect(() => ref.current!.showModal(), []);
	const added = useRef<{ book: Entry; done: number } | null>(null);
	const byUrl = kind === "video" || kind === "problem";
	const submit = async (form: FormData) => {
		const value = (k: string) => String(form.get(k) ?? "").trim();
		const chosen = value("topic") || null;
		const main = value("main");
		if (byUrl && /^https?:\/\//.test(main)) {
			const made = await createFromUrl(main, chosen);
			if (made?.kind === kind) {
				return made;
			}
			if (made) {
				return made;
			}
			throw new Error(
				kind === "video"
					? "That isn't a YouTube link."
					: "That isn't a LeetCode link. Type the problem's name instead.",
			);
		}
		if (kind === "video") {
			throw new Error("Paste the video's YouTube link.");
		}
		const author = value("author");
		const cover = Number(value("cover"));
		// If adding a chapter fails, pressing Add again carries on instead of making a second book.
		added.current ??= {
			book: await create({
				kind,
				title: main,
				topic: chosen,
				meta: { ...(author && { author }), ...(cover && { cover }) },
			}),
			done: 0,
		};
		const { book } = added.current;
		const chapters = kind === "book" ? chapterLines(value("chapters")) : [];
		while (added.current.done < chapters.length) {
			const i = added.current.done;
			await create({ kind: "chapter", parent_id: book.id, title: chapters[i], position: i + 1 });
			added.current.done = i + 1;
		}
		return book;
	};
	return (
		<dialog ref={ref} onClose={onClose} aria-label="Add to your library">
			<form
				onSubmit={(e) => {
					e.preventDefault();
					setBusy(true);
					setError("");
					submit(new FormData(e.currentTarget))
						.then(
							(made) => {
								ref.current?.close();
								go(`/e/${made.id}`);
							},
							(error_: Error) => setError(error_.message),
						)
						.finally(() => setBusy(false));
				}}
			>
				<div className="segmented" role="group" aria-label="What to add">
					{SHELVES.map((s) => (
						<button
							key={s.kind}
							type="button"
							aria-pressed={kind === s.kind}
							onClick={() => setKind(s.kind)}
						>
							{KIND_LABEL[s.kind]}
						</button>
					))}
				</div>
				{kind === "book" ? (
					<BookFields />
				) : (
					<label>
						{kind === "video"
							? "YouTube link"
							: kind === "problem"
								? "LeetCode link or name"
								: "Name"}
						<input name="main" required autoFocus key={kind} />
					</label>
				)}
				<label>
					Topic
					<input
						name="topic"
						list="topics"
						key={`t-${kind}`}
						defaultValue={topic ?? (kind === "problem" ? "DSA" : "")}
						placeholder="Pick one or type a new one"
					/>
				</label>
				<datalist id="topics">
					{topics.data?.map((t) => (
						<option key={t.name} value={t.name} />
					))}
				</datalist>
				{error && (
					<p className="error" role="alert">
						{error}
					</p>
				)}
				<div className="row">
					<span className="grow" />
					<button type="button" onClick={() => ref.current!.close()}>
						Cancel
					</button>
					<button type="submit" className="primary" disabled={busy}>
						{busy ? "Adding…" : `Add ${KIND_LABEL[kind].toLowerCase()}`}
					</button>
				</div>
			</form>
		</dialog>
	);
}
