import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { api, create, useApi } from "./api.ts";
import type { Entry, Kind } from "./api.ts";
import { BookFields } from "./book-search.tsx";
import { chapterLines } from "./chapters.ts";
import { Cover } from "./cover.tsx";
import { EntryView, Peek } from "./entry.tsx";
import { Finds } from "./finds-view.tsx";
import { History } from "./history.tsx";
import { A, go, useUrl } from "./router.tsx";
import { Trash } from "./trash.tsx";
import { againAt, day, isDue, resultOf } from "./problems.ts";
import { ThemeButton } from "./theme.tsx";
import { HistoryIcon, Icon } from "./icons.tsx";
import { count, Flags, MiniPage, topicsOf } from "./kept.tsx";
import { KINDS, RESULTS, WATCH, watchOf, WORDS } from "./words.ts";
import { METHOD, openWithPasskey, passkeysWork, SecurityDialog } from "./security.tsx";
import {
	clock,
	Composer,
	createFromUrl,
	KIND_LABEL,
	Markdown,
	nameOf,
	pathOf,
	SnippetCard,
} from "./snippets.tsx";

/** Finds are still being tried out, so only the local copy shows them. The apps do the same in Profile.swift. */
const HAS_FINDS = import.meta.env.DEV;

type LockReason = { code: string; error: string; passkeys?: boolean };
type Topic = { name: string; count: number };
const SHELVES = (["note", "book", "video", "problem"] as const).map((kind) => ({
	kind,
	path: `/${KINDS[kind].many.toLowerCase()}`,
	label: KINDS[kind].many,
	empty: KINDS[kind].empty,
}));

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
	const tabs = useRef<HTMLElement>(null);
	// On a phone the tabs scroll sideways, so bring the one you're on into view.
	useEffect(() => {
		const on = tabs.current?.querySelector<HTMLElement>("[aria-current]");
		tabs.current?.scrollTo({ left: (on?.offsetLeft ?? 0) - tabs.current.offsetLeft - 40 });
	}, [url.pathname, ready]);
	const onFinds = HAS_FINDS && /^\/finds(?:\/|$)/.test(url.pathname);
	useLayoutEffect(() => {
		document.documentElement.dataset.side = onFinds ? "finds" : "notes";
	}, [onFinds]);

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
	// Old links from when pages were called concepts.
	const path = url.pathname === "/concepts" ? "/pages" : url.pathname;
	const shelf = SHELVES.find((s) => s.path === path);
	const id = /^\/e\/([\w-]+)$/.exec(path)?.[1];
	const topic = path.startsWith("/t/") ? decodeURIComponent(path.slice(3)) : null;
	return (
		<>
			<header className="top">
				<div className="top-start">
					<A href="/" className="wordmark">
						Margin
						{import.meta.env.DEV && <span> Local</span>}
					</A>
					{HAS_FINDS && (
						<nav className="sides" aria-label="Side">
							<A href="/" aria-current={onFinds ? undefined : "true"}>
								{WORDS.notes}
							</A>
							<A href="/finds" aria-current={onFinds ? "true" : undefined}>
								{KINDS.find.many}
							</A>
						</nav>
					)}
				</div>
				{!onFinds && (
					<nav ref={tabs} className="shelves" aria-label="Main">
						<A href="/" aria-current={path === "/" || topic ? "page" : undefined}>
							{WORDS.everything}
						</A>
						{SHELVES.map((s) => (
							<A key={s.path} href={s.path} aria-current={shelf === s ? "page" : undefined}>
								{s.label}
							</A>
						))}
					</nav>
				)}
				<div className="tools">
					<A
						href="/history"
						className="button"
						title={WORDS.history}
						aria-label={WORDS.history}
						aria-current={path === "/history" ? "page" : undefined}
					>
						<HistoryIcon />
					</A>
					<A
						href="/trash"
						className="button"
						title={WORDS.trash}
						aria-label={WORDS.trash}
						aria-current={path === "/trash" ? "page" : undefined}
					>
						<Icon name="trash" />
					</A>
					<ThemeButton />
					{hasLock && (
						<button
							type="button"
							title={WORDS.security}
							aria-label={WORDS.security}
							onClick={() => setSecurity(true)}
						>
							<Icon name="lock" />
						</button>
					)}
					<button
						type="button"
						className="primary"
						title={onFinds ? WORDS.saveFind : WORDS.new}
						aria-label={onFinds ? WORDS.saveFind : WORDS.new}
						onClick={() =>
							onFinds
								? window.dispatchEvent(new Event("save-find"))
								: setAdding(shelf?.kind ?? "note")
						}
					>
						<Icon name="plus" />
					</button>
				</div>
			</header>
			<div className={peek ? "stage with-peek" : "stage"}>
				<main>
					{onFinds ? (
						<Finds
							id={path.slice(7) || null}
							q={url.searchParams.get("q") ?? ""}
							only={url.searchParams.get("only") ?? ""}
						/>
					) : id ? (
						<EntryView key={id} id={id} note={url.searchParams.get("note")} onPeek={setPeek} />
					) : path === "/trash" ? (
						<Trash />
					) : path === "/history" ? (
						<History />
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

/** "Solve again", or the day to. */
function againText(e: Entry) {
	const at = againAt(e.tries ?? []);
	return !at
		? WORDS.notTried
		: isDue(e.tries)
			? WORDS.solveAgain
			: `${WORDS.solveAgain} ${day(at)}`;
}

export function EntryTile({ e }: { e: Entry }) {
	return (
		<A href={pathOf(e)} className={`card tile tile-${e.kind}`}>
			{e.kind === "book" && <Cover e={e} />}
			{e.kind === "video" && e.meta.youtube && (
				<img src={`https://i.ytimg.com/vi/${e.meta.youtube}/mqdefault.jpg`} alt="" loading="lazy" />
			)}
			<span className="tile-text">
				<strong>{nameOf(e)}</strong>
				<small>
					{[
						e.meta.author || KIND_LABEL[e.kind],
						e.meta.length && clock(e.meta.length),
						e.meta.difficulty,
						e.kind === "problem" && againText(e),
						e.kind !== "video" && topicsOf(e).join(", "),
						e.snippets && `${e.snippets} ${e.snippets === 1 ? "note" : "notes"}`,
					]
						.filter(Boolean)
						.join(" · ")}
				</small>
			</span>
		</A>
	);
}

/** A page as a small sheet of paper, or a book with a flag for each of its notes. */
function KeptTile({ e }: { e: Entry }) {
	return (
		<A href={pathOf(e)} className={`kept-tile kept-${e.kind}`}>
			{e.kind === "book" ? (
				<span className="flagged">
					<Flags id={e.id} n={e.snippets} />
					<Cover e={e} small />
				</span>
			) : (
				<MiniPage e={e} />
			)}
			<strong>{nameOf(e)}</strong>
			<small>
				{[e.meta.author, e.snippets > 0 && count(e.snippets, "note")]
					.filter(Boolean)
					.map((line) => (
						<span key={String(line)}>{line}</span>
					))}
			</small>
		</A>
	);
}

/** Up means you needed less help. */
function ProblemRow({ e }: { e: Entry }) {
	const tries = [...(e.tries ?? [])]
		.sort((a, b) => a[0] - b[0])
		.flatMap(([, how]) => resultOf(how) ?? [])
		.slice(-6);
	// Results go from the best to the worst in words.json.
	const y = (r: (typeof tries)[number]) => 5 + RESULTS.indexOf(r) * 14;
	const w = 90 / Math.max(3, tries.length);
	const due = isDue(e.tries);
	return (
		<A href={pathOf(e)} className="problem-row">
			<span>
				<strong>{nameOf(e)}</strong>
				<small>{e.meta.difficulty}</small>
			</span>
			<svg
				viewBox="0 0 90 40"
				role="img"
				aria-label={tries.map((r) => r.label).join(", ") || WORDS.notTried}
			>
				<path d="M0 38H90" className="floor" />
				<path
					d={tries.map((r, i) => `${i ? "V" : "M0 "}${y(r)}H${(i + 1) * w}`).join("")}
					className="steps"
				/>
			</svg>
			<small className={due ? "due" : ""}>{againText(e)}</small>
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

/** A try with nothing written says something on its problem's page, and nothing among other notes. */
const isBareTry = (e: Entry) => Boolean(e.meta.result) && !e.body;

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
		? (found.data ?? []).filter((e) => e.kind !== "find" && (!topic || topicsOf(e).includes(topic)))
		: all.filter((e) => e.kind !== "chapter" && !isBareTry(e));
	const error = q ? found.error : list.error;
	const finds =
		HAS_FINDS && q && !topic ? (found.data ?? []).filter((e) => e.kind === "find").length : 0;
	return (
		<>
			<div className="search">
				<input
					type="search"
					aria-label="Search"
					placeholder={topic ? `Search ${topic}` : WORDS.searchEverything}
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
			{finds > 0 && (
				<p className="other-side">
					<A href={`/finds?q=${encodeURIComponent(q)}`}>
						{finds} {finds === 1 ? KINDS.find.one : KINDS.find.many} →
					</A>
				</p>
			)}
			{q && found.data && !items.length && <p className="muted">Nothing matches “{q}”.</p>}
			{topic && !q ? (
				<>
					<About items={items} />
					{list.data?.length === 0 && <p className="muted">{WORDS.nothingAbout}</p>}
				</>
			) : (
				<Wall
					items={items}
					first={
						q ? undefined : (
							<div className="card new-note">
								<Composer placeholder={WORDS.writeNote} />
							</div>
						)
					}
				/>
			)}
			{!q && !topic && recent.length >= 200 && (
				<button
					type="button"
					className="more"
					onClick={() =>
						void api<Array<Entry>>(`/entries?before=${all.at(-1)!.created_at}`).then((more) =>
							setOlder([...older, ...more]),
						)
					}
				>
					{WORDS.showMore}
				</button>
			)}
		</>
	);
}

/** Things of one kind, the way their own tab shows them. */
function Things({ kind, items }: { kind: Kind; items: Array<Entry> }) {
	return (
		<div className={`shelf shelf-${kind}`}>
			{items.map((e) =>
				kind === "video" ? (
					<EntryTile key={e.id} e={e} />
				) : kind === "problem" ? (
					<ProblemRow key={e.id} e={e} />
				) : (
					<KeptTile key={e.id} e={e} />
				),
			)}
		</div>
	);
}

/** What you saved about a topic. Your notes are inside each thing, and searching still finds them. */
function About({ items }: { items: Array<Entry> }) {
	return SHELVES.map(({ kind, label }) => {
		const these = items.filter((e) => e.kind === kind);
		return (
			these.length > 0 && (
				<section key={kind}>
					<h2>{label}</h2>
					<Things kind={kind} items={these} />
				</section>
			)
		);
	});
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
	const [only, setOnly] = useState("");
	const filters =
		kind === "video"
			? WATCH.map((w) => ({ ...w, fits: (e: Entry) => watchOf(e).id === w.id }))
			: kind === "problem"
				? [
						{ id: "due", label: WORDS.solveAgain, fits: (e: Entry) => isDue(e.tries) },
						{ id: "new", label: WORDS.notTried, fits: (e: Entry) => !e.tries?.length },
					]
				: [];
	const fits = filters.find((f) => f.id === only)?.fits ?? (() => true);
	const shown = (data ?? []).filter(fits);
	const groups = Map.groupBy(shown, (e) => e.topic ?? WORDS.noTopic);
	return (
		<>
			<h1>{label}</h1>
			{error && <p className="error">{error}</p>}
			{data?.length === 0 && (
				<div className="empty">
					<p>{empty}</p>
					<button type="button" className="primary" onClick={onAdd}>
						{WORDS.new} {KIND_LABEL[kind].toLowerCase()}
					</button>
				</div>
			)}
			{filters.length > 0 && Boolean(data?.length) && (
				<div className="segmented watch" role="group" aria-label="Show">
					{[{ id: "", label: WORDS.all, fits: () => true }, ...filters].map((w) => (
						<button
							key={w.id}
							type="button"
							aria-pressed={only === w.id}
							onClick={() => setOnly(w.id)}
						>
							{w.label} <small>{data!.filter(w.fits).length}</small>
						</button>
					))}
				</div>
			)}
			{[...groups].map(([topic, items]) => (
				<section key={topic}>
					<h2>{topic}</h2>
					<Things kind={kind} items={items} />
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
			throw new Error(kind === "video" ? WORDS.notYouTube : WORDS.notLeetCode);
		}
		if (kind === "video") {
			throw new Error(WORDS.notYouTube);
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
		<dialog
			ref={ref}
			onClose={onClose}
			aria-label={`${WORDS.new} ${KIND_LABEL[kind].toLowerCase()}`}
		>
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
				<div className="segmented" role="group" aria-label="What to create">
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
							? WORDS.videoField
							: kind === "problem"
								? WORDS.problemField
								: WORDS.name}
						<input name="main" required autoFocus key={kind} />
					</label>
				)}
				<label>
					{WORDS.topic}
					<input
						name="topic"
						list="topics"
						key={`t-${kind}`}
						defaultValue={topic ?? (kind === "problem" ? "DSA" : "")}
						placeholder="Optional. Pick one or type a new one"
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
						{WORDS.cancel}
					</button>
					<button type="submit" className="primary" disabled={busy}>
						{busy ? WORDS.creating : WORDS.create}
					</button>
				</div>
			</form>
		</dialog>
	);
}
