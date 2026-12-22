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
	Source,
} from "./snippets.tsx";
import { tableFromTabs } from "./rich.ts";
import { day, resultOf } from "./problems.ts";
import { WORDS } from "./words.ts";

/** A picture that opens full size, since diagrams are rarely readable small. */
function Zoomable({ src, alt }: { src: string; alt: string }) {
	const ref = useRef<HTMLDialogElement>(null);
	return (
		<>
			<button type="button" className="zoomable" onClick={() => ref.current!.showModal()}>
				<img src={src} alt={alt} loading="lazy" />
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
	const [editing, setEditing] = useState(false);
	const [linking, setLinking] = useState(false);
	const [text, setText] = useState(e.body);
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

	let kept: ReactNode;
	if (type === "quote") {
		kept = <Quote e={e} />;
	} else if (type === "image" && media) {
		kept = <Zoomable src={media} alt={e.body || e.extra || WORDS.picture} />;
	} else if (type === "drawing" || type === "ink") {
		kept = <InkPreview strokes={e.meta.strokes ?? []} label={e.extra || WORDS.drawing} />;
	} else {
		kept = <SnippetBody e={beside ? { ...e, body: "" } : e} />;
	}
	const editor = (
		<form
			className="own-editor"
			onSubmit={(ev) => {
				ev.preventDefault();
				patch(e.id, { body: text }).then(() => setEditing(false), fail);
			}}
		>
			<textarea
				autoFocus
				aria-label={WORDS.ownWords}
				className={type === "code" ? "mono" : ""}
				placeholder={WORDS.ownWords}
				rows={Math.min(16, Math.max(3, text.split("\n").length + 1))}
				value={text}
				onChange={(ev) => setText(ev.target.value)}
				onKeyDown={(ev) => {
					if (ev.key === "Enter" && (ev.metaKey || ev.ctrlKey)) {
						ev.currentTarget.form!.requestSubmit();
					}
				}}
			/>
			<div className="row">
				<button type="submit" className="primary">
					{WORDS.save}
				</button>
				<button type="button" onClick={() => setEditing(false)}>
					{WORDS.cancel}
				</button>
			</div>
		</form>
	);
	const edit = () => {
		setText(e.body);
		setEditing(true);
	};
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
			className={`leaf leaf-${type} ${key ? "key" : ""} ${focused ? "arrived" : ""}`}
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
				{editing && !beside ? editor : kept}
				{e.meta.source && <Source {...e.meta.source} />}
			</div>
			{beside && (
				<div className="own">
					{editing ? (
						editor
					) : e.body ? (
						<Markdown text={e.body} />
					) : (
						<button type="button" className="own-empty" onClick={edit}>
							{WORDS.ownWords}
						</button>
					)}
				</div>
			)}
			<div className="leaf-actions">
				{type === "quote" && !shaped && (
					<button
						type="button"
						aria-pressed={Boolean(key)}
						onClick={() => void patch(e.id, { meta: { key: !key } }).catch(fail)}
					>
						{WORDS.keyIdea}
					</button>
				)}
				{(!beside || e.body || type === "drawing") && (
					<button type="button" onClick={edit}>
						{WORDS.edit}
					</button>
				)}
				<button type="button" onClick={() => setLinking(true)}>
					{e.links ? `${WORDS.linked} ${e.links}` : WORDS.link}
				</button>
				<DeleteButton onDelete={() => remove(e.id).catch(fail)} />
			</div>
			{error && (
				<p className="error" role="alert">
					{error}
				</p>
			)}
			{linking && <LinkPicker entry={e} onClose={() => setLinking(false)} />}
		</article>
	);
}
