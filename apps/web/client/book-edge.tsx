import { useLayoutEffect, useRef, useState } from "react";
import type { Entry } from "./api.ts";
import { edgeOf, ROOM, rowsOf } from "./edge.ts";
import { A } from "./router.tsx";
import { nameOf, pathOf } from "./snippets.tsx";

/** The book seen from its page edge. Each stretch is a chapter, and opens it. */
export function BookEdge({ chapters }: { chapters: Array<Entry> }) {
	const [over, setOver] = useState<string | null>(null);
	const [width, setWidth] = useState(1000);
	const ref = useRef<HTMLElement>(null);
	const spans = edgeOf(chapters);
	const shown = spans.length > 1;
	useLayoutEffect(() => {
		if (!ref.current) {
			return;
		}
		setWidth(ref.current.clientWidth);
		const watch = new ResizeObserver(([e]) => setWidth(e.contentRect.width));
		watch.observe(ref.current);
		return () => watch.disconnect();
	}, [shown]);
	if (!shown) {
		return null;
	}
	const picked = spans.find((s) => s.chapter.id === over) ?? spans[0];
	const rows = rowsOf(spans, width);
	return (
		<section ref={ref} className="edge-block" aria-label="Chapters">
			{rows.map((row) => (
				<div key={row[0].chapter.id} className={`edge ${rows.length > 1 ? "edge-short" : ""}`}>
					{row.map((s) => (
						<A
							key={s.chapter.id}
							href={pathOf(s.chapter)}
							aria-current={s === picked ? "true" : undefined}
							style={{ flex: `${s.share * 100} 0 ${ROOM}px` }}
							onPointerEnter={() => setOver(s.chapter.id)}
							onFocus={() => setOver(s.chapter.id)}
						>
							<b>{spans.indexOf(s) + 1}</b>
							<span>{nameOf(s.chapter)}</span>
						</A>
					))}
				</div>
			))}
			<A href={pathOf(picked.chapter)} className="edge-picked">
				<strong>Chapter {spans.indexOf(picked) + 1}</strong>
				<p>{nameOf(picked.chapter)}</p>
			</A>
		</section>
	);
}
