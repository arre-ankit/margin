import { useEffect, useMemo, useRef, useState } from "react";
import { useApi } from "./api.ts";
import type { Entry } from "./api.ts";
import { day } from "./problems.ts";
import { count, NoteLine } from "./kept.tsx";
import { WORDS } from "./words.ts";

/** When you added each thing and wrote each note, oldest first. */
type Library = { things: Array<number>; notes: Array<number> };

/** Midnight, so many days ago. */
const startOf = (ago: number) => {
	const d = new Date();
	return new Date(d.getFullYear(), d.getMonth(), d.getDate() - ago).getTime();
};
const long = (at: number) =>
	new Date(at).toLocaleDateString(undefined, {
		day: "numeric",
		month: "long",
		...(new Date(at).getFullYear() !== new Date().getFullYear() && { year: "numeric" }),
	});
/** Past this many notes a day is solid ink, so more loops would only slow the line down. */
const LOOPS = 16;

export function History() {
	const { data, error } = useApi<Library>("/history");
	if (error) {
		return <p className="error">{error}</p>;
	}
	if (!data) {
		return null;
	}
	return data.notes.length ? (
		<Rewind library={data} />
	) : (
		<>
			<h1>{WORDS.history}</h1>
			<p className="muted">{WORDS.noHistory}</p>
		</>
	);
}

function Rewind({ library }: { library: Library }) {
	// From your first note, but at least a month so the line has some length, and at most a year.
	const days = Math.min(365, Math.max(30, Math.ceil((startOf(0) - library.notes[0]) / 86_400_000)));
	const starts = useMemo(
		() => Array.from({ length: days + 2 }, (_, i) => startOf(days - i)),
		[days],
	);
	const perDay = useMemo(() => {
		const n = Array.from({ length: days + 1 }, () => 0);
		let d = 0;
		for (const at of library.notes) {
			while (d < days && at >= starts[d + 1]) {
				d++;
			}
			if (at >= starts[0]) {
				n[d]++;
			}
		}
		return n;
	}, [library, starts, days]);
	const [at, setAt] = useState(days);
	const [playing, setPlaying] = useState(false);
	const [width, setWidth] = useState(0);
	const line = useRef<HTMLDivElement>(null);
	useEffect(() => {
		const watch = new ResizeObserver(() => setWidth(line.current?.clientWidth ?? 0));
		watch.observe(line.current!);
		return () => watch.disconnect();
	}, []);
	useEffect(() => {
		if (!playing) {
			return;
		}
		// About seven seconds, however long the history is.
		const timer = setInterval(
			() => setAt((d) => Math.min(days, d + Math.ceil(days / 100))),
			Math.max(70, 7000 / days),
		);
		return () => clearInterval(timer);
	}, [playing, days]);
	useEffect(() => {
		if (at >= days) {
			setPlaying(false);
		}
	}, [at, days]);

	const until = starts[at + 1];
	const known = library.notes.filter((t) => t < until).length;
	const things = library.things.filter((t) => t < until).length;
	const height = 150;
	const path = useMemo(() => penLine(perDay, width, height), [perDay, width]);
	const x = ((at + 1) / (days + 1)) * width;
	const pick = (clientX: number) => {
		const box = line.current!.getBoundingClientRect();
		const d = Math.floor(((clientX - box.left) / box.width) * (days + 1));
		setAt(Math.max(0, Math.min(days, d)));
	};
	const fewer = library.notes.length - known;
	return (
		<div className="history">
			<header>
				<div>
					<p className="muted">{WORDS.knewOn}</p>
					<h1>{at === days ? "Today" : long(starts[at])}</h1>
				</div>
				<div>
					<p className="said">
						{count(known, "note")} across {count(things, "thing")}
						{fewer > 0 && `, ${fewer} fewer than now`}.
					</p>
					<button
						type="button"
						className="primary"
						onClick={() => {
							if (!playing) {
								setAt(0);
							}
							setPlaying(!playing);
						}}
					>
						{playing ? "Stop" : `Play the last ${days} days`}
					</button>
				</div>
			</header>
			<div
				ref={line}
				className="pen-line"
				role="slider"
				tabIndex={0}
				aria-label="Day"
				aria-valuemin={0}
				aria-valuemax={days}
				aria-valuenow={at}
				aria-valuetext={long(starts[at])}
				onPointerDown={(e) => {
					setPlaying(false);
					e.currentTarget.setPointerCapture(e.pointerId);
					pick(e.clientX);
				}}
				onPointerMove={(e) => e.currentTarget.hasPointerCapture(e.pointerId) && pick(e.clientX)}
				onKeyDown={(e) => {
					const by = { ArrowLeft: -1, ArrowDown: -1, ArrowRight: 1, ArrowUp: 1 }[e.key];
					const to = e.key === "Home" ? 0 : e.key === "End" ? days : by && at + by;
					if (to !== undefined) {
						e.preventDefault();
						setPlaying(false);
						setAt(Math.max(0, Math.min(days, to)));
					}
				}}
			>
				<svg viewBox={`0 0 ${width || 1} ${height}`} aria-hidden="true">
					<clipPath id="written">
						<rect y="-20" width={x} height={height + 40} />
					</clipPath>
					<path d={path} className="later" />
					<path d={path} clipPath="url(#written)" />
				</svg>
				<span className="nib" style={{ left: Math.min(width - 2, x) }} />
			</div>
			<div className="pen-days" aria-hidden="true">
				{[0, 0.2, 0.4, 0.6, 0.8, 1].map((f) => (
					<small key={f}>{f === 1 ? "Today" : day(starts[Math.round(f * days)])}</small>
				))}
			</div>
			<DayNotes from={starts[at]} to={until} n={perDay[at]} still={!playing} />
		</div>
	);
}

/** What was written on one day. Waits until you stop moving, so dragging doesn't ask for every day. */
function DayNotes({ from, to, n, still }: { from: number; to: number; n: number; still: boolean }) {
	const [range, setRange] = useState<string | null>(null);
	const [all, setAll] = useState(false);
	useEffect(() => {
		setAll(false);
		if (!still || !n) {
			setRange(null);
			return;
		}
		const timer = setTimeout(() => setRange(`&after=${from}&before=${to}`), 160);
		return () => clearTimeout(timer);
	}, [from, to, n, still]);
	const { data, error } = useApi<Array<Entry>>(range && `/entries?kind=snippet${range}`);
	const notes = data ?? [];
	return (
		<section className="day-notes" aria-live="polite">
			{error && <p className="error">{error}</p>}
			{!n && <p className="muted">{WORDS.quietDay}</p>}
			{notes.slice(0, all ? undefined : 3).map((e) => (
				<NoteLine key={e.id} e={e} />
			))}
			{notes.length > 3 && !all && (
				<button type="button" onClick={() => setAll(true)}>
					Show all {notes.length}
				</button>
			)}
		</section>
	);
}

/** One loop of the pen is one note. Quiet days are a straight line. */
function penLine(perDay: Array<number>, width: number, height: number): string {
	const floor = height - 22;
	const dw = width / perDay.length;
	let d = `M0 ${floor}`;
	const f = (n: number) => n.toFixed(1);
	for (const [k, n] of perDay.entries()) {
		const x = k * dw;
		if (!n) {
			d += `L${f(x + dw)} ${f(floor - ((k * 7) % 3) * 0.5)}`;
			continue;
		}
		const loops = Math.min(n, LOOPS);
		const w = dw / loops;
		for (let j = 0; j < loops; j++) {
			const wobble = 0.7 + (((k * 13 + j * 29) % 17) / 17) * 0.3;
			const h = floor * Math.min(0.98, 0.24 + 0.09 * n) * wobble;
			const a = x + j * w;
			const b = a + w;
			const lean = Math.max(4, h * 0.11);
			const top = f(floor - h);
			d += `C${f(a + lean * 1.5)} ${f(floor - h * 0.3)} ${f(b + lean)} ${top} ${f((a + b) / 2)} ${top}S${f(a - lean * 0.2)} ${floor} ${f(b)} ${floor}`;
		}
	}
	return d;
}
