import { useState } from "react";
import { patch } from "./api.ts";
import type { Entry } from "./api.ts";
import { tableFromTabs } from "./markdown.ts";
import { WORDS } from "./words.ts";

const rows = (text: string, least: number) =>
	Math.min(
		18,
		Math.max(
			least,
			text.split("\n").reduce((n, line) => n + Math.ceil((line.length + 1) / 64), 1),
		),
	);

/** Changes a note: what you kept, your own words about it, or both. */
export function NoteEditor({
	e,
	ownOnly = false,
	onClose,
}: {
	e: Entry;
	ownOnly?: boolean;
	onClose: () => void;
}) {
	const { type, rich } = e.meta;
	const both = type === "quote" && !ownOnly;
	// Tables saved as plain text are easier to change once they look like tables.
	const table = both && !rich ? tableFromTabs(e.extra) : null;
	const [kept, setKept] = useState(table ?? e.extra);
	const [own, setOwn] = useState(e.body);
	const [busy, setBusy] = useState(false);
	const [error, setError] = useState("");
	const field = (label: string, value: string, set: (v: string) => void, first: boolean) => (
		<textarea
			autoFocus={first}
			aria-label={label}
			className={type === "code" ? "mono" : ""}
			placeholder={label}
			rows={rows(value, first ? 3 : 2)}
			value={value}
			onChange={(ev) => set(ev.target.value)}
			onKeyDown={(ev) => {
				if (ev.key === "Enter" && (ev.metaKey || ev.ctrlKey)) {
					ev.preventDefault();
					ev.currentTarget.form!.requestSubmit();
				}
			}}
		/>
	);
	return (
		<form
			className="own-editor"
			onSubmit={(ev) => {
				ev.preventDefault();
				if (busy || (both && !kept.trim())) {
					return;
				}
				setBusy(true);
				patch(e.id, {
					body: own,
					...(both && kept !== (table ?? e.extra) && { extra: kept }),
					...(both && table && kept !== table && { meta: { rich: true } }),
				}).then(onClose, (x: Error) => {
					setBusy(false);
					setError(x.message);
				});
			}}
		>
			{both && <div className="kept-field">{field(WORDS.keptText, kept, setKept, true)}</div>}
			{field(WORDS.ownWords, own, setOwn, !both)}
			<div className="row">
				<button type="submit" className="primary" disabled={busy || (both && !kept.trim())}>
					{WORDS.save}
				</button>
				<button type="button" onClick={onClose}>
					{WORDS.cancel}
				</button>
			</div>
			{error && (
				<p className="error" role="alert">
					{error}
				</p>
			)}
		</form>
	);
}
