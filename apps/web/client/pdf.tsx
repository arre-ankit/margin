import * as pdfjs from "pdfjs-dist";
import type { PDFDocumentProxy, PDFPageProxy } from "pdfjs-dist";
import workerUrl from "pdfjs-dist/build/pdf.worker.min.mjs?url";
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import type { Anchor, Entry } from "./api.ts";
import { InkSurface, INKS, PenTools } from "./ink.tsx";
import type { Pen, Stroke } from "./ink.tsx";
import { WORDS } from "./words.ts";

/** Where a note was marked on this page. A merged note can be marked on more than one. */
const anchorOn = (e: Entry, page: number) =>
	[e.meta.anchor, ...(e.meta.also ?? [])].find((a) => a?.page === page);

pdfjs.GlobalWorkerOptions.workerSrc = workerUrl;
const OPTIONS = {
	cMapUrl: "/pdfjs/cmaps/",
	standardFontDataUrl: "/pdfjs/standard_fonts/",
	wasmUrl: "/pdfjs/wasm/",
	iccUrl: "/pdfjs/iccs/",
};
export const openPdf = (src: { url: string } | { data: ArrayBuffer }) =>
	pdfjs.getDocument({ ...src, ...OPTIONS });

type Rect = [number, number, number, number];
type Tool = "read" | "clip" | "pen";
type Handlers = {
	onQuote: (text: string, anchor: Anchor) => Promise<void>;
	onClip: (image: Blob, anchor: Anchor) => Promise<void>;
	onInk: (page: number, strokes: Array<Stroke>, height: number) => Promise<void>;
	onMark: (id: string) => void;
};

/** The first page as an image, for the bookshelf. */
export async function coverOf(doc: PDFDocumentProxy): Promise<Blob | null> {
	const page = await doc.getPage(1);
	const viewport = page.getViewport({ scale: 480 / page.getViewport({ scale: 1 }).width });
	const canvas = document.createElement("canvas");
	canvas.width = viewport.width;
	canvas.height = viewport.height;
	await page.render({ canvas, viewport }).promise;
	return new Promise((ok) => canvas.toBlob(ok, "image/jpeg", 0.85));
}

type OutlineItem = Awaited<ReturnType<PDFDocumentProxy["getOutline"]>>[number];
/** Chapters listed in the PDF's own table of contents, with the page each starts on. */
export async function chaptersOf(
	doc: PDFDocumentProxy,
): Promise<Array<{ title: string; startPage: number }>> {
	const top = (await doc.getOutline()) ?? [];
	// Many books group chapters into parts, so look one level down as well.
	const numbered = top
		.flatMap((i) => [i, ...(i.items as Array<OutlineItem>)])
		.filter((i) => /^(chapter\s+\w+|\d{1,2}[.:]?\s+\D)/i.test(i.title.trim()));
	const found = [];
	for (const item of numbered.length >= 3 ? numbered : top) {
		const dest = typeof item.dest === "string" ? await doc.getDestination(item.dest) : item.dest;
		const ref: unknown = dest?.[0];
		if (ref === undefined || ref === null) {
			continue;
		}
		const index =
			typeof ref === "number" ? ref : await doc.getPageIndex(ref as never).catch(() => -1);
		if (index >= 0) {
			found.push({ title: item.title.trim(), startPage: index + 1 });
		}
	}
	return found;
}

function Page({
	doc,
	number,
	width,
	ratio,
	tool,
	pen,
	marks,
	ink,
	flash,
	onInk,
	onClip,
	onMark,
}: {
	doc: PDFDocumentProxy;
	number: number;
	width: number;
	ratio: number;
	tool: Tool;
	pen: Pen;
	marks: Array<Entry>;
	ink: Array<Stroke>;
	flash: string | undefined;
	onInk: (page: number, strokes: Array<Stroke>, height: number) => void;
	onClip: Handlers["onClip"];
	onMark: Handlers["onMark"];
}) {
	const box = useRef<HTMLDivElement>(null);
	const canvas = useRef<HTMLCanvasElement>(null);
	const text = useRef<HTMLDivElement>(null);
	const [near, setNear] = useState(false);
	const [page, setPage] = useState<PDFPageProxy | null>(null);
	const [drag, setDrag] = useState<Rect | null>(null);
	const start = useRef<[number, number] | null>(null);

	useEffect(() => {
		const io = new IntersectionObserver(([e]) => setNear(e.isIntersecting), {
			rootMargin: "1200px 0px",
		});
		io.observe(box.current!);
		return () => io.disconnect();
	}, []);
	useEffect(() => {
		if (!near) {
			return;
		}
		let live = true;
		void doc.getPage(number).then((p) => live && setPage(p));
		return () => {
			live = false;
		};
	}, [near, doc, number]);

	const base = page?.getViewport({ scale: 1 });
	const scale = base ? width / base.width : 1;
	const height = base ? base.height * scale : width * ratio;

	useEffect(() => {
		if (!near || !page || !canvas.current || !text.current) {
			return;
		}
		const dpr = Math.min(window.devicePixelRatio || 1, 2);
		const c = canvas.current;
		const viewport = page.getViewport({ scale: scale * dpr });
		c.width = Math.floor(viewport.width);
		c.height = Math.floor(viewport.height);
		const task = page.render({ canvas: c, viewport });
		task.promise.catch(() => {});
		const holder = text.current;
		holder.replaceChildren();
		const layer = new pdfjs.TextLayer({
			textContentSource: page.streamTextContent(),
			container: holder,
			viewport: page.getViewport({ scale }),
		});
		layer.render().catch(() => {});
		return () => {
			task.cancel();
			layer.cancel();
		};
	}, [near, page, scale]);

	const point = (e: React.PointerEvent): [number, number] => {
		const r = box.current!.getBoundingClientRect();
		return [
			Math.min(1, Math.max(0, (e.clientX - r.left) / r.width)),
			Math.min(1, Math.max(0, (e.clientY - r.top) / r.height)),
		];
	};
	return (
		<div
			ref={box}
			className="pdf-page"
			data-page={number}
			style={{ width, height, ["--total-scale-factor" as string]: scale }}
		>
			{near && (
				<>
					<canvas ref={canvas} role="img" aria-label={`Page ${number}`} />
					{marks.flatMap((m) =>
						anchorOn(m, number)?.rects?.map((r, i) => (
							<button
								key={m.id + i}
								type="button"
								tabIndex={i ? -1 : 0}
								aria-label={`Go to note: ${(m.extra || m.body || WORDS.screenshot).slice(0, 60)}`}
								className={`mark ${m.meta.type === "image" ? "clip" : ""} ${flash === m.id ? "flash" : ""}`}
								style={{
									left: `${r[0] * 100}%`,
									top: `${r[1] * 100}%`,
									width: `${r[2] * 100}%`,
									height: `${r[3] * 100}%`,
								}}
								onClick={() => onMark(m.id)}
							/>
						)),
					)}
					<div ref={text} className="textLayer" />
					<InkSurface
						strokes={ink}
						pen={tool === "pen" ? pen : null}
						height={(1000 * height) / width}
						onChange={(s) => onInk(number, s, (1000 * height) / width)}
					/>
					{tool === "clip" && (
						<div
							className="clipper"
							onPointerDown={(e) => {
								e.currentTarget.setPointerCapture(e.pointerId);
								start.current = point(e);
							}}
							onPointerMove={(e) => {
								if (!start.current) {
									return;
								}
								const [x, y] = point(e);
								const [sx, sy] = start.current;
								setDrag([Math.min(x, sx), Math.min(y, sy), Math.abs(x - sx), Math.abs(y - sy)]);
							}}
							onPointerUp={() => {
								start.current = null;
								setDrag(null);
								if (!drag || drag[2] < 0.02 || drag[3] < 0.01) {
									return;
								}
								const from = canvas.current!;
								const out = document.createElement("canvas");
								out.width = Math.round(drag[2] * from.width);
								out.height = Math.round(drag[3] * from.height);
								out
									.getContext("2d")!
									.drawImage(from, -drag[0] * from.width, -drag[1] * from.height);
								const rect = drag;
								out.toBlob(
									(b) => b && void onClip(b, { page: number, rects: [rect] }),
									"image/png",
								);
							}}
						>
							{drag && (
								<div
									className="clip-box"
									style={{
										left: `${drag[0] * 100}%`,
										top: `${drag[1] * 100}%`,
										width: `${drag[2] * 100}%`,
										height: `${drag[3] * 100}%`,
									}}
								/>
							)}
						</div>
					)}
				</>
			)}
		</div>
	);
}

/** Merge the many small boxes a text selection produces into one box per line. */
function lines(rects: Array<Rect>): Array<Rect> {
	const out: Array<Rect> = [];
	for (const r of rects.filter((x) => x[2] > 0.001 && x[3] > 0.001 && x[3] < 0.2)) {
		const same = out.find((o) => Math.abs(o[1] + o[3] / 2 - (r[1] + r[3] / 2)) < o[3] / 2);
		if (!same) {
			out.push([...r]);
			continue;
		}
		const right = Math.max(same[0] + same[2], r[0] + r[2]);
		const bottom = Math.max(same[1] + same[3], r[1] + r[3]);
		same[0] = Math.min(same[0], r[0]);
		same[1] = Math.min(same[1], r[1]);
		same[2] = right - same[0];
		same[3] = bottom - same[1];
	}
	return out.map((r) => r.map((n) => Math.round(n * 1e4) / 1e4) as Rect);
}

const words = (t: string) =>
	t
		.toLowerCase()
		.replace(/^\s*(?:chapter\s+)?\d{1,2}[\s.:)-]+/, "")
		.replaceAll(/[^\p{L}\p{N}]+/gu, " ")
		.trim();

export function PdfReader({
	url,
	startPage: knownStart,
	chapter,
	wide,
	onWide,
	onClose,
	snippets,
	target,
	...on
}: {
	url: string;
	startPage: number | undefined;
	/** Used to find the right page in the PDF's own contents when no start page is set. */
	chapter: string | undefined;
	wide: boolean;
	onWide: () => void;
	onClose: () => void;
	snippets: Array<Entry>;
	/** Jump here. `key` changes each time so the same spot can be visited twice. */
	target: { anchor: Anchor; id?: string; key: number } | null;
} & Handlers) {
	const [doc, setDoc] = useState<PDFDocumentProxy | null>(null);
	const [foundStart, setFoundStart] = useState<number>();
	const startPage = knownStart ?? foundStart ?? 1;
	const [error, setError] = useState("");
	const [ratio, setRatio] = useState(1.4);
	const [fit, setFit] = useState(0);
	const [zoom, setZoom] = useState(1);
	const [current, setCurrent] = useState(startPage);
	const [typed, setTyped] = useState<string | null>(null);
	const [tool, setTool] = useState<Tool>("read");
	const [pen, setPen] = useState<Pen>({ color: INKS[2].color, size: 5, erase: false });
	const [picked, setPicked] = useState<{
		text: string;
		anchor: Anchor;
		x: number;
		y: number;
	} | null>(null);
	const [flash, setFlash] = useState<string>();
	const [status, setStatus] = useState("");
	const scroller = useRef<HTMLDivElement>(null);
	const handlers = useRef(on);
	handlers.current = on;

	useEffect(() => {
		setDoc(null);
		setError("");
		const task = openPdf({ url });
		task.promise.then(
			async (d) => {
				const v = (await d.getPage(1)).getViewport({ scale: 1 });
				setRatio(v.height / v.width);
				if (chapter && !knownStart) {
					const name = words(chapter);
					const list = await chaptersOf(d).catch(() => []);
					setFoundStart(
						list.find((c) => words(c.title) === name || words(c.title).startsWith(`${name} `))
							?.startPage,
					);
				}
				setDoc(d);
			},
			(error_: Error) => {
				if (!task.destroyed) {
					setError(`This PDF couldn't be opened. ${error_.message}`);
				}
			},
		);
		return () => void task.destroy();
		// The start page only matters when the PDF first opens.
		// oxlint-disable-next-line react-hooks/exhaustive-deps
	}, [url]);

	useEffect(() => {
		const el = scroller.current!;
		const ro = new ResizeObserver(() => setFit(Math.max(240, el.clientWidth - 24)));
		ro.observe(el);
		return () => ro.disconnect();
	}, []);

	const jump = useCallback((page: number, y = 0) => {
		const el = scroller.current;
		const target = el?.querySelector<HTMLElement>(`[data-page="${page}"]`);
		if (!el || !target) {
			return;
		}
		el.scrollTo({ top: target.offsetTop + Math.max(0, y * target.offsetHeight - 120) - 8 });
	}, []);
	const ready = Boolean(doc && fit);
	useEffect(() => {
		if (ready) {
			jump(startPage);
		}
	}, [ready, startPage, jump]);
	useEffect(() => {
		if (!ready || !target) {
			return;
		}
		const y = target.anchor.rects?.[0]?.[1] ?? 0;
		jump(target.anchor.page, y);
		setFlash(target.id);
		// Pages on the way can turn out taller than guessed, so settle once they've drawn.
		const settle = setTimeout(() => jump(target.anchor.page, y), 350);
		const end = setTimeout(() => setFlash(undefined), 2200);
		return () => {
			clearTimeout(settle);
			clearTimeout(end);
		};
	}, [ready, target, jump]);

	// Selecting text offers to highlight it. selectionchange also covers touch handles on an iPad.
	useEffect(() => {
		let timer: ReturnType<typeof setTimeout>;
		const read = () => {
			const sel = window.getSelection();
			const text = sel?.toString().replaceAll(/\s+/g, " ").trim();
			const el = scroller.current;
			if (!sel?.rangeCount || !text || !el?.contains(sel.anchorNode)) {
				return setPicked(null);
			}
			const range = sel.getRangeAt(0);
			const node = range.startContainer;
			const page = (node instanceof Element ? node : node.parentElement)?.closest<HTMLElement>(
				".pdf-page",
			);
			if (!page) {
				return setPicked(null);
			}
			const p = page.getBoundingClientRect();
			const rects = lines(
				[...range.getClientRects()]
					.filter((r) => r.top >= p.top - 1 && r.bottom <= p.bottom + 1)
					.map((r) => [
						(r.left - p.left) / p.width,
						(r.top - p.top) / p.height,
						r.width / p.width,
						r.height / p.height,
					]),
			);
			if (!rects.length) {
				return setPicked(null);
			}
			const last = rects.at(-1)!;
			setPicked({
				text,
				anchor: { page: Number(page.dataset["page"]), rects },
				x: page.offsetLeft + (last[0] + last[2] / 2) * p.width,
				y: page.offsetTop + (last[1] + last[3]) * p.height + 8,
			});
		};
		const later = () => {
			clearTimeout(timer);
			timer = setTimeout(read, 200);
		};
		document.addEventListener("selectionchange", later);
		return () => {
			clearTimeout(timer);
			document.removeEventListener("selectionchange", later);
		};
	}, []);

	// Ink is kept here while you write and saved shortly after you pause.
	const [draft, setDraft] = useState<Record<number, Array<Stroke>>>({});
	const waiting = useRef(new Map<number, { strokes: Array<Stroke>; height: number }>());
	const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
	const chain = useRef(Promise.resolve());
	const flush = useCallback(() => {
		clearTimeout(timer.current);
		const jobs = [...waiting.current];
		waiting.current.clear();
		// One at a time, so a page's first save finishes before its second begins.
		for (const [page, job] of jobs) {
			chain.current = chain.current
				.then(() => handlers.current.onInk(page, job.strokes, job.height))
				.then(
					() => setStatus(""),
					(e: Error) => {
						if (!waiting.current.has(page)) {
							waiting.current.set(page, job);
						}
						setStatus(`The drawing isn't saved yet. ${e.message}`);
					},
				);
		}
	}, []);
	useEffect(() => flush, [flush]);
	const inkChanged = (page: number, strokes: Array<Stroke>, height: number) => {
		setDraft((d) => ({ ...d, [page]: strokes }));
		waiting.current.set(page, { strokes, height });
		clearTimeout(timer.current);
		timer.current = setTimeout(flush, 900);
	};
	const savedInk = (page: number) =>
		snippets.find((s) => s.meta.type === "ink" && s.meta.anchor?.page === page)?.meta.strokes ?? [];
	const inkOn = (page: number) => draft[page] ?? savedInk(page);

	const guard = (job: Promise<void>) =>
		job.then(
			() => setStatus(""),
			(error_: Error) => setStatus(error_.message),
		);
	const quote = () => {
		if (!picked) {
			return;
		}
		void guard(on.onQuote(picked.text, picked.anchor));
		window.getSelection()?.removeAllRanges();
		setPicked(null);
	};
	const width = Math.round(fit * zoom);
	// Zooming or resizing changes every page's height, so put the reader back where it was.
	const place = useRef({ page: startPage, part: 0 });
	useLayoutEffect(() => {
		const el = scroller.current;
		const page = el?.querySelector<HTMLElement>(`[data-page="${place.current.page}"]`);
		if (el && page) {
			el.scrollTop = page.offsetTop + place.current.part * page.offsetHeight;
		}
	}, [width]);
	return (
		<section className="reader" aria-label="PDF">
			<div className="reader-bar">
				<div className="segmented" role="group" aria-label="Tool">
					{(
						[
							["read", WORDS.highlight],
							["clip", WORDS.screenshot],
							["pen", WORDS.pen],
						] as const
					).map(([id, label]) => (
						<button
							key={id}
							type="button"
							aria-pressed={tool === id}
							onClick={() => {
								flush();
								setTool(id);
							}}
						>
							{label}
						</button>
					))}
				</div>
				{tool === "pen" && (
					<PenTools
						pen={pen}
						setPen={setPen}
						canUndo={inkOn(current).length > 0}
						undo={() => inkChanged(current, inkOn(current).slice(0, -1), 1000 * ratio)}
					/>
				)}
				<span className="grow" />
				<label className="page-jump">
					<input
						aria-label="Page"
						inputMode="numeric"
						value={typed ?? String(current)}
						onFocus={(e) => e.target.select()}
						onChange={(e) => setTyped(e.target.value)}
						onBlur={() => setTyped(null)}
						onKeyDown={(e) => {
							if (e.key !== "Enter") {
								return;
							}
							const n = Number(typed);
							if (doc && n >= 1 && n <= doc.numPages) {
								jump(Math.floor(n));
							}
							e.currentTarget.blur();
						}}
					/>
					<span>of {doc?.numPages ?? "–"}</span>
				</label>
				<button
					type="button"
					aria-label="Zoom out"
					onClick={() => setZoom(Math.max(0.5, zoom - 0.25))}
				>
					−
				</button>
				<button
					type="button"
					aria-label="Zoom in"
					onClick={() => setZoom(Math.min(3, zoom + 0.25))}
				>
					+
				</button>
				<button type="button" className="widen" onClick={onWide}>
					{wide ? "Smaller" : "Larger"}
				</button>
				<button type="button" onClick={onClose}>
					{WORDS.closePdf}
				</button>
			</div>
			{(status || tool === "clip") && (
				<p className={status ? "reader-note error" : "reader-note"} role="status">
					{status || "Drag a box around a diagram to save it as a note."}
				</p>
			)}
			<div
				ref={scroller}
				className={`reader-pages tool-${tool}`}
				onScroll={(e) => {
					const el = e.currentTarget;
					const middle = el.scrollTop + el.clientHeight / 3;
					const pages = el.querySelectorAll<HTMLElement>(".pdf-page");
					let lo = 0;
					let hi = pages.length - 1;
					while (lo < hi) {
						const mid = (lo + hi + 1) >> 1;
						if (pages[mid].offsetTop <= middle) {
							lo = mid;
						} else {
							hi = mid - 1;
						}
					}
					const at = pages[lo];
					if (!at) {
						return;
					}
					setCurrent(lo + 1);
					place.current = { page: lo + 1, part: (el.scrollTop - at.offsetTop) / at.offsetHeight };
				}}
			>
				{error && <p className="error pad">{error}</p>}
				{!doc && !error && <p className="muted pad">Opening the PDF…</p>}
				{ready &&
					Array.from({ length: doc!.numPages }, (_, i) => i + 1).map((n) => (
						<Page
							key={n}
							doc={doc!}
							number={n}
							width={width}
							ratio={ratio}
							tool={tool}
							pen={pen}
							flash={flash}
							ink={inkOn(n)}
							marks={snippets.filter((s) => anchorOn(s, n) && s.meta.type !== "ink")}
							onInk={inkChanged}
							onClip={(blob, anchor) => guard(on.onClip(blob, anchor))}
							onMark={on.onMark}
						/>
					))}
				{picked && tool === "read" && (
					<button
						type="button"
						className="pick primary"
						style={{ left: picked.x, top: picked.y }}
						onPointerDown={(e) => e.preventDefault()}
						onClick={quote}
					>
						{WORDS.highlight}
					</button>
				)}
			</div>
		</section>
	);
}
