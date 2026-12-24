import { useEffect, useRef, useState } from "react";
import type { ReactNode } from "react";
import { fileUrl, patch, remove, upload } from "./api.ts";
import type { Entry } from "./api.ts";
import { DrawPad, InkPreview, toPng } from "./ink.tsx";
import {
	clock,
	DeleteButton,
	LinkPicker,
	Markdown,
	Quote,
	SnippetBody,
	SourceButton,
	Sources,
} from "./snippets.tsx";
import { tableFromTabs } from "./markdown.ts";
import { useMergeTarget, useMerging } from "./merging.tsx";
import { NoteEditor } from "./note-editor.tsx";
import { day, resultOf } from "./problems.ts";
import { WORDS } from "./words.ts";

/** A picture that opens full size, since diagrams are rarely readable small. */
function Zoomable({ src, alt }: { src: string; alt: string }) {
	const ref = useRef<HTMLDialogElement>(null);
	const small = useRef<HTMLImageElement>(null);
	// The box takes the picture's own shape, so nothing shows around it.
	const open = () => {
		const { naturalWidth: w, naturalHeight: h } = small.current!;
		if (w && h) {
			ref.current!.style.setProperty("--shape", String(w / h));
			ref.current!.style.setProperty("--most", `${w * 3}px`);
		}
		ref.current!.showModal();
	};
	return (
		<>
			<button type="button" className="zoomable" onClick={open}>
				<img ref={small} src={src} alt={alt} loading="lazy" />
			</button>
			<dialog ref={ref} className="lightbox" aria-label={alt}>
				<button type="button" aria-label="Close" onClick={() => ref.current!.close()}>
					<img src={src} alt={alt} />
				</button>
			</dialog>
		</>
	);
}

/**
 * One note on a page, laid out like an annotated book: where it's from in the left margin, what was
 * kept in the middle, and your own words about it on the right.
 */
export function Leaf({
	e,
	focused,
	onAnchor,
	onTime,
}: {
	e: Entry;
	focused: boolean;
	onAnchor?: ((e: Entry) => void) | undefined;
	onTime?: ((t: number) => void) | undefined;
}) {
	/** "own" is just your words beside it; "all" is the note itself too. */
	const [editing, setEditing] = useState<false | "own" | "all">(false);
	const merging = useMerging();
	const target = useMergeTarget(e);
	const [linking, setLinking] = useState(false);
	const [sourced, setSourced] = useState(false);
	const [error, setError] = useState("");
	const ref = useRef<HTMLElement>(null);
	useEffect(() => {
		if (focused) {
			ref.current?.scrollIntoView({ block: "center", behavior: "smooth" });
		}
	}, [focused]);
	const { type, anchor, t, key } = e.meta;
	const media = fileUrl(e, "media");
	const shaped = type === "quote" && Boolean(e.meta.rich || tableFromTabs(e.extra));
	const fail = (x: Error) => setError(x.message);
	// Your own words are the note itself for plain text and code; for everything else they sit beside it.
	const beside = type !== "text" && type !== "code";

	const inKept = editing === "all" && (!beside || type === "quote");
	const editor = <NoteEditor e={e} ownOnly={editing === "own"} onClose={() => setEditing(false)} />;

	let kept: ReactNode;
	if (inKept) {
		kept = editor;
	} else if (type === "quote") {
		kept = <Quote e={e} />;
	} else if (type === "image" && media) {
		kept = <Zoomable src={media} alt={e.body || e.extra || WORDS.picture} />;
	} else if (type === "drawing" || type === "ink") {
		kept = <InkPreview strokes={e.meta.strokes ?? []} label={e.extra || WORDS.drawing} />;
	} else {
		kept = <SnippetBody e={beside ? { ...e, body: "" } : e} />;
	}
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
			className={`leaf leaf-${type} ${key ? "key" : ""} ${focused ? "arrived" : ""} ${target.className}`}
		>
			<div className="where">
				{/* A page number is only worth showing when it opens the PDF there. */}
				{anchor && onAnchor && (
					<button
						type="button"
						title={`Open the PDF at page ${anchor.page}`}
						onClick={() => onAnchor(e)}
					>
						p. {anchor.page}
					</button>
				)}
				{t !== undefined && onTime && (
					<button type="button" title="Play from here" onClick={() => onTime(t)}>
						{clock(t)}
					</button>
				)}
			</div>
			<div className="kept">
				{e.meta.result && (
					<p className="try">
						<strong>{resultOf(e.meta.result)?.label}</strong> <small>{day(e.created_at)}</small>
					</p>
				)}
				{kept}
				{sourced && <Sources e={e} />}
			</div>
			{beside && (
				<div className="own">
					{inKept ? null : editing ? (
						editor
					) : e.body ? (
						<Markdown text={e.body} />
					) : (
						<button type="button" className="own-empty" onClick={() => setEditing("own")}>
							{WORDS.ownWords}
						</button>
					)}
				</div>
			)}
			<div className="leaf-actions" hidden={Boolean(editing)}>
				{type === "quote" && !shaped && (
					<button
						type="button"
						aria-pressed={Boolean(key)}
						onClick={() => void patch(e.id, { meta: { key: !key } }).catch(fail)}
					>
						{WORDS.keyIdea}
					</button>
				)}
				{(!beside || e.body || type === "drawing" || type === "quote") && (
					<button type="button" onClick={() => setEditing("all")}>
						{WORDS.edit}
					</button>
				)}
				{merging?.can(e) && (
					<button type="button" title={WORDS.mergeWith} onClick={() => merging.choose(e)}>
						{WORDS.merge}
					</button>
				)}
				<button type="button" onClick={() => setLinking(true)}>
					{e.links ? `${WORDS.linked} ${e.links}` : WORDS.link}
				</button>
				<SourceButton e={e} open={sourced} onToggle={() => setSourced(!sourced)} />
				<DeleteButton onDelete={() => remove(e.id).catch(fail)} />
			</div>
			{error && (
				<p className="error" role="alert">
					{error}
				</p>
			)}
			{target.button}
			{linking && <LinkPicker entry={e} onClose={() => setLinking(false)} />}
		</article>
	);
}
