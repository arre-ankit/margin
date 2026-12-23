import { createContext, useContext, useEffect, useMemo, useState } from "react";
import type { ReactNode } from "react";
import { api, changed } from "./api.ts";
import type { Entry } from "./api.ts";
import { canMerge } from "./merge.ts";
import { WORDS } from "./words.ts";

type Merging = {
	/** The note you chose to merge, while you pick the other. */
	chosen: Entry | null;
	can: (e: Entry) => boolean;
	choose: (e: Entry) => void;
	pick: (e: Entry) => void;
};
const Context = createContext<Merging | null>(null);
export const useMerging = () => useContext(Context);

/** Lets the notes on one page be merged. `notes` are in the order you see them, which is the order they join in. */
export function MergeNotes({
	notes,
	onMerged,
	children,
}: {
	notes: Array<Entry>;
	onMerged: (id: string) => void;
	children: ReactNode;
}) {
	const [id, setId] = useState("");
	const [gone, setGone] = useState("");
	const [busy, setBusy] = useState(false);
	const [error, setError] = useState("");
	const chosen = notes.find((n) => n.id === id) ?? null;
	const picking = Boolean(chosen);

	useEffect(() => {
		if (!picking) {
			return;
		}
		const stop = (e: KeyboardEvent) => e.key === "Escape" && setId("");
		window.addEventListener("keydown", stop);
		return () => window.removeEventListener("keydown", stop);
	}, [picking]);
	useEffect(() => {
		if (!gone || error) {
			return;
		}
		const t = setTimeout(() => setGone(""), 10_000);
		return () => clearTimeout(t);
	}, [gone, error]);

	const run = async (job: () => Promise<void>) => {
		setBusy(true);
		setError("");
		try {
			await job();
			changed();
		} catch (error_) {
			setError((error_ as Error).message);
		}
		setBusy(false);
	};
	const value: Merging = {
		chosen,
		can: (e) => notes.some((n) => canMerge(e, n)),
		choose: (e) => {
			setGone("");
			setError("");
			setId(e.id);
		},
		pick: (e) => {
			if (!chosen || busy) {
				return;
			}
			const [first, second] = [chosen, e].sort((a, b) => notes.indexOf(a) - notes.indexOf(b));
			void run(async () => {
				const made = await api<Entry & { gone: string }>(`/entries/${first.id}/merge`, "POST", {
					with: second.id,
				});
				setId("");
				setGone(made.gone);
				onMerged(made.id);
			});
		},
	};
	const undo = () =>
		void run(async () => {
			await api(`/entries/${gone}/unmerge`, "POST");
			setGone("");
		});
	const close = () => {
		setId("");
		setGone("");
		setError("");
	};
	return (
		<Context value={value}>
			{children}
			{(chosen || gone || error) && (
				<div className="merge-bar" role="status">
					<span>{error || (chosen ? WORDS.mergePick : WORDS.merged)}</span>
					{gone && !error && (
						<button type="button" className="primary" disabled={busy} onClick={undo}>
							{WORDS.undo}
						</button>
					)}
					<button type="button" onClick={close}>
						{chosen ? WORDS.cancel : WORDS.close}
					</button>
				</div>
			)}
		</Context>
	);
}

/** While you're picking, a note is one big button, or steps back if it can't be merged. */
export function useMergeTarget(e: Entry): { className: string; button: ReactNode } {
	const merging = useMerging();
	return useMemo(() => {
		if (!merging?.chosen) {
			return { className: "", button: null };
		}
		if (merging.chosen.id === e.id) {
			return { className: "merge-chosen", button: null };
		}
		return canMerge(merging.chosen, e)
			? {
					className: "merge-option",
					button: (
						<button
							type="button"
							className="merge-target"
							aria-label={WORDS.mergeThis}
							onClick={() => merging.pick(e)}
						/>
					),
				}
			: { className: "merge-not", button: null };
	}, [merging, e]);
}
