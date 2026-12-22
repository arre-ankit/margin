import { getStroke } from "perfect-freehand";
import { useMemo, useRef, useState } from "react";
import type { PointerEvent } from "react";

/** Points are x, y, pressure, on a surface that is always 1000 units wide. */
export type Stroke = { points: Array<[number, number, number]>; color: string; size: number };
export type Pen = { color: string; size: number; erase: boolean };

export const INKS = [
	{ name: "Black", color: "#1b2422" },
	{ name: "Blue", color: "#1f5fd0" },
	{ name: "Red", color: "#d0392b" },
];

const cache = new WeakMap<Stroke, string>();
function strokePath(stroke: Stroke): string {
	const hit = cache.get(stroke);
	if (hit) {
		return hit;
	}
	const pts = getStroke(stroke.points, {
		size: stroke.size,
		thinning: 0.55,
		smoothing: 0.5,
		streamline: 0.4,
		simulatePressure: stroke.points.every((p) => p[2] === 0.5),
	}) as Array<[number, number]>;
	if (!pts.length) {
		return "";
	}
	let d = `M${pts[0][0].toFixed(1)} ${pts[0][1].toFixed(1)}Q`;
	pts.forEach(([x, y], i) => {
		const [nx, ny] = pts[(i + 1) % pts.length];
		d += `${x.toFixed(1)} ${y.toFixed(1)} ${((x + nx) / 2).toFixed(1)} ${((y + ny) / 2).toFixed(1)} `;
	});
	d += "Z";
	cache.set(stroke, d);
	return d;
}

export function Strokes({ strokes }: { strokes: Array<Stroke> }) {
	return strokes.map((s, i) => <path key={i} d={strokePath(s)} fill={s.color} />);
}

/** A cropped, read-only picture of some strokes. */
export function InkPreview({ strokes, label }: { strokes: Array<Stroke>; label: string }) {
	const box = useMemo(() => {
		const xs = strokes.flatMap((s) => s.points.map((p) => p[0]));
		const ys = strokes.flatMap((s) => s.points.map((p) => p[1]));
		const lo = (v: Array<number>) => v.reduce((a, b) => Math.min(a, b), Infinity) - 16;
		const hi = (v: Array<number>) => v.reduce((a, b) => Math.max(a, b), -Infinity) + 16;
		const [x, y] = [lo(xs), lo(ys)];
		return `${x} ${y} ${hi(xs) - x} ${hi(ys) - y}`;
	}, [strokes]);
	if (!strokes.length) {
		return null;
	}
	return (
		<svg className="ink-preview" viewBox={box} role="img" aria-label={label}>
			<Strokes strokes={strokes} />
		</svg>
	);
}

export function InkSurface({
	strokes,
	onChange,
	pen,
	height,
}: {
	strokes: Array<Stroke>;
	onChange: (strokes: Array<Stroke>) => void;
	pen: Pen | null;
	height: number;
}) {
	const [live, setLive] = useState<Stroke | null>(null);
	const drawing = useRef<Stroke | null>(null);
	const penSeen = useRef(false);
	const latest = useRef(strokes);
	latest.current = strokes;

	const at = (
		e: PointerEvent<SVGSVGElement>,
		n: { clientX: number; clientY: number; pressure: number },
	) => {
		const r = e.currentTarget.getBoundingClientRect();
		const scale = 1000 / r.width;
		return [
			Math.round((n.clientX - r.left) * scale * 10) / 10,
			Math.round((n.clientY - r.top) * scale * 10) / 10,
			Math.round((n.pressure || 0.5) * 100) / 100,
		] as [number, number, number];
	};
	const erase = ([x, y]: [number, number, number]) => {
		const kept = latest.current.filter(
			(s) => !s.points.some((p) => Math.hypot(p[0] - x, p[1] - y) < 14),
		);
		if (kept.length !== latest.current.length) {
			latest.current = kept;
			onChange(kept);
		}
	};
	const finish = () => {
		const done = drawing.current;
		drawing.current = null;
		setLive(null);
		if (done?.points.length) {
			onChange([...latest.current, done]);
		}
	};
	return (
		<svg
			className={pen ? "ink-surface active" : "ink-surface"}
			viewBox={`0 0 1000 ${height}`}
			onPointerDown={(e) => {
				if (!pen || e.button) {
					return;
				}
				if (e.pointerType === "pen") {
					penSeen.current = true;
				}
				// Once a stylus is in use, a resting palm shouldn't draw.
				if (e.pointerType === "touch" && penSeen.current) {
					return;
				}
				e.currentTarget.setPointerCapture(e.pointerId);
				const point = at(e, e);
				if (pen.erase) {
					return erase(point);
				}
				drawing.current = { points: [point], color: pen.color, size: pen.size };
				setLive(drawing.current);
			}}
			onPointerMove={(e) => {
				if (!pen || !e.currentTarget.hasPointerCapture(e.pointerId)) {
					return;
				}
				if (pen.erase) {
					return erase(at(e, e));
				}
				if (!drawing.current) {
					return;
				}
				const events = e.nativeEvent.getCoalescedEvents?.() ?? [];
				const more = (events.length ? events : [e.nativeEvent]).map((n) => at(e, n));
				drawing.current = { ...drawing.current, points: [...drawing.current.points, ...more] };
				setLive(drawing.current);
			}}
			onPointerUp={finish}
			onPointerCancel={finish}
		>
			<Strokes strokes={live ? [...strokes, live] : strokes} />
		</svg>
	);
}

export function PenTools({
	pen,
	setPen,
	undo,
	canUndo,
}: {
	pen: Pen;
	setPen: (p: Pen) => void;
	undo: () => void;
	canUndo: boolean;
}) {
	return (
		<div className="pen-tools" role="group" aria-label="Pen">
			{INKS.map((ink) => (
				<button
					key={ink.name}
					type="button"
					className="ink-dot"
					aria-label={`${ink.name} ink`}
					aria-pressed={!pen.erase && pen.color === ink.color}
					style={{ color: ink.color }}
					onClick={() => setPen({ ...pen, color: ink.color, erase: false })}
				/>
			))}
			<button
				type="button"
				aria-pressed={pen.size > 6}
				onClick={() => setPen({ ...pen, size: pen.size > 6 ? 5 : 11, erase: false })}
			>
				Thick
			</button>
			<button
				type="button"
				aria-pressed={pen.erase}
				onClick={() => setPen({ ...pen, erase: !pen.erase })}
			>
				Erase
			</button>
			<button type="button" onClick={undo} disabled={!canUndo}>
				Undo
			</button>
		</div>
	);
}

/** A white PNG of the strokes, so the handwriting can be read and searched. */
export async function toPng(strokes: Array<Stroke>, height: number): Promise<Blob> {
	const canvas = document.createElement("canvas");
	canvas.width = 1000;
	canvas.height = Math.ceil(height);
	const g = canvas.getContext("2d")!;
	g.fillStyle = "#fff";
	g.fillRect(0, 0, canvas.width, canvas.height);
	for (const s of strokes) {
		g.fillStyle = s.color;
		g.fill(new Path2D(strokePath(s)));
	}
	return new Promise((ok, no) =>
		canvas.toBlob((b) => (b ? ok(b) : no(new Error("Couldn't save the drawing."))), "image/png"),
	);
}

export function DrawPad({
	initial = [],
	initialHeight = 600,
	onSave,
	onCancel,
}: {
	initial?: Array<Stroke>;
	initialHeight?: number;
	onSave: (strokes: Array<Stroke>, height: number) => Promise<void>;
	onCancel: () => void;
}) {
	const [strokes, setStrokes] = useState(initial);
	const [height, setHeight] = useState(initialHeight);
	const [pen, setPen] = useState<Pen>({ color: INKS[0].color, size: 5, erase: false });
	const [busy, setBusy] = useState(false);
	const [error, setError] = useState("");
	return (
		<div className="drawpad">
			<div className="paper">
				<InkSurface strokes={strokes} onChange={setStrokes} pen={pen} height={height} />
			</div>
			<div className="row wrap">
				<PenTools
					pen={pen}
					setPen={setPen}
					undo={() => setStrokes(strokes.slice(0, -1))}
					canUndo={strokes.length > 0}
				/>
				<button type="button" onClick={() => setHeight(height + 400)}>
					More paper
				</button>
				<span className="grow" />
				<button type="button" onClick={onCancel}>
					Cancel
				</button>
				<button
					type="button"
					className="primary"
					disabled={!strokes.length || busy}
					onClick={() => {
						setBusy(true);
						onSave(strokes, height)
							.catch((error_: Error) => setError(error_.message))
							.finally(() => setBusy(false));
					}}
				>
					{busy ? "Saving…" : "Save drawing"}
				</button>
			</div>
			{error && <p className="error">{error}</p>}
		</div>
	);
}
