import { useState } from "react";
import { fileUrl, patch, useApi } from "./api.ts";
import type { Entry } from "./api.ts";
import { InkPreview } from "./ink.tsx";
import { A } from "./router.tsx";
import { nameOf, originOf, pathOf, plainText } from "./snippets.tsx";
import { WORDS } from "./words.ts";

export const count = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
export const topicsOf = (e: Entry) => [...(e.topic ? [e.topic] : []), ...(e.meta.topics ?? [])];

/** The same numbers for the same text every time, so nothing changes its looks. */
function steady(text: string): () => number {
	let h = 2_166_136_261;
	for (const c of text) {
		h = Math.imul(h ^ c.codePointAt(0)!, 16_777_619);
	}
	return () => {
		h = Math.imul(h ^ (h >>> 15), 2_246_822_507);
		h = Math.imul(h ^ (h >>> 13), 3_266_489_909);
		h ^= h >>> 16;
		return (h >>> 0) / 4_294_967_296;
	};
}
/** The most flags a cover has room for. */
const MOST = 44;
/** One flag for each note. */
export function Flags({ id, n }: { id: string; n: number }) {
	const r = steady(`${id}f`);
	return (
		<span className="flags" aria-hidden="true">
			{Array.from({ length: Math.min(n, MOST) }, (_, i) => (
				<i key={i} style={{ height: 6 + r() * 6, marginTop: r() * 4 }} />
			))}
		</span>
	);
}

/** A note as a line of your notebook: yellow is what you highlighted, blue is what you wrote. */
export function NoteLine({ e }: { e: Entry }) {
	const { type } = e.meta;
	const picture = fileUrl(e, "media");
	const text = plainText(e.body || e.extra) || nameOf(e);
	const short = text.length > 170 ? `${text.slice(0, 170).trimEnd()}…` : text;
	return (
		<A href={pathOf(e)} className="note-line">
			{type === "code" ? (
				<pre>{e.body.split("\n").slice(0, 7).join("\n")}</pre>
			) : type === "drawing" || type === "ink" ? (
				<InkPreview strokes={e.meta.strokes ?? []} label={e.extra || WORDS.drawing} />
			) : type === "image" && picture ? (
				<img src={picture} alt={e.body || e.extra || WORDS.picture} loading="lazy" />
			) : (
				<p className={type === "quote" && !e.body ? "lit" : "penned"}>
					<span>{short}</span>
				</p>
			)}
			<small>{originOf(e) || e.topic}</small>
		</A>
	);
}

/** A tiny copy of a page: its name, then a mark for each note on it. */
export function MiniPage({ e }: { e: Entry }) {
	const r = steady(`${e.id}m`);
	const marks: Array<React.ReactNode> = [];
	let y = 44;
	for (const [i, [type, size]] of (e.lines ?? []).entries()) {
		if (y > 178) {
			break;
		}
		if (type === "image" || type === "drawing" || type === "ink" || type === "artifact") {
			const h = Math.min(44, 190 - y);
			marks.push(
				<g key={i} fill="none" stroke="#1f55b8" strokeWidth="2" strokeLinecap="round">
					<rect x="17" y={y} width="116" height={h} stroke="#cfcab9" strokeWidth="1.5" />
					<path
						d={`M28 ${y + h * 0.72}q18 ${-h * 0.8} 34 ${-h * 0.2}t30 ${-h * 0.1}t28 ${-h * 0.2}`}
					/>
				</g>,
			);
			y += h + 11;
			continue;
		}
		const rows = Math.max(1, Math.min(5, Math.ceil(size / 34)));
		for (let k = 0; k < rows && y < 190; k++) {
			const w = k === rows - 1 ? 34 + r() * 54 : 104 + r() * 12;
			marks.push(
				type === "quote" ? (
					<g key={`${i}-${k}`}>
						<rect x="15" y={y - 3} width={w + 2} height="8" fill="#ffe887" />
						<rect x="16" y={y} width={w} height="2" fill="#8c8870" />
					</g>
				) : (
					<rect
						key={`${i}-${k}`}
						x={type === "code" ? 16 + (k % 3) * 8 : 16}
						y={y}
						width={type === "code" ? w * 0.6 : w}
						height="2.4"
						fill={type === "code" ? "#6f7a76" : "#1f55b8"}
					/>
				),
			);
			y += 10;
		}
		y += 9;
	}
	return (
		<svg className="mini-page" viewBox="0 0 150 200" aria-hidden="true">
			<rect
				x="16"
				y="18"
				width={Math.min(118, 20 + nameOf(e).length * 5)}
				height="8"
				fill="#1b2422"
			/>
			{marks}
		</svg>
	);
}

/** The topics of a page or a book, and the place to change them. */
export function Topics({ entry }: { entry: Entry }) {
	const mine = topicsOf(entry);
	const [open, setOpen] = useState(false);
	const [text, setText] = useState("");
	const [error, setError] = useState("");
	const all = useApi<Array<{ name: string }>>(open ? "/topics" : null);
	const names = [...new Set([...(all.data ?? []).map((t) => t.name), ...mine])];
	const typed = text.trim();
	const same = (t: string) => t.toLowerCase() === typed.toLowerCase();
	const shown = names.filter((t) => t.toLowerCase().includes(typed.toLowerCase()));
	const flip = (name: string) => {
		const [topic = null, ...topics] = mine.includes(name)
			? mine.filter((t) => t !== name)
			: [...mine, name];
		setText("");
		patch(entry.id, { topic, meta: { topics } }).then(
			() => setError(""),
			(x: Error) => setError(x.message),
		);
	};
	return (
		<div className="tags">
			{mine.map((t) => (
				<A key={t} className="tag" href={`/t/${encodeURIComponent(t)}`}>
					{t}
				</A>
			))}
			<button type="button" aria-expanded={open} onClick={() => setOpen(!open)}>
				{open ? WORDS.done : mine.length ? WORDS.changeTopics : WORDS.addTopic}
			</button>
			{open && (
				<form
					className="tag-picker"
					onSubmit={(e) => {
						e.preventDefault();
						if (typed) {
							flip(names.find(same) ?? shown[0] ?? typed);
						}
					}}
					onKeyDown={(e) => e.key === "Escape" && setOpen(false)}
				>
					<input
						autoFocus
						maxLength={60}
						placeholder={WORDS.findTopic}
						aria-label={WORDS.findTopic}
						value={text}
						onChange={(e) => setText(e.target.value)}
					/>
					<div className="tags">
						{shown.map((t) => (
							<button
								key={t}
								type="button"
								className="tag"
								aria-pressed={mine.includes(t)}
								onClick={() => flip(t)}
							>
								{t}
							</button>
						))}
						{typed && !names.some(same) && (
							<button type="button" className="tag" onClick={() => flip(typed)}>
								Make “{typed}”
							</button>
						)}
					</div>
				</form>
			)}
			{error && <p className="error">{error}</p>}
		</div>
	);
}
