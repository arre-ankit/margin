import { useState } from "react";
import { api, changed, useApi } from "./api.ts";
import type { Entry } from "./api.ts";
import { DeleteButton, KIND_LABEL, nameOf } from "./snippets.tsx";
import { WORDS } from "./words.ts";

const DAY = 24 * 60 * 60_000;

export function Trash() {
	const { data, error: loadError } = useApi<{ days: number; entries: Entry[] }>("/trash");
	const [error, setError] = useState("");
	const [now] = useState(() => Date.now());
	const run = (path: string, method: string) =>
		api(path, method).then(changed, (e: Error) => setError(e.message));
	return (
		<>
			<h1>{WORDS.trash}</h1>
			{(error || loadError) && (
				<p className="error" role="alert">
					{error || loadError}
				</p>
			)}
			{data && (
				<p className="muted">
					{data.entries.length
						? `Things stay here for ${data.days} days, then they’re gone for good.`
						: `${WORDS.trashEmpty}. Anything you delete stays here for ${data.days} days.`}
				</p>
			)}
			<ul className="links trash">
				{data?.entries.map((e) => {
					const left = Math.max(0, Math.ceil(((e.deleted_at ?? 0) + data.days * DAY - now) / DAY));
					return (
						<li key={e.id}>
							<span className="link-text grow link-row">
								<span>{nameOf(e)}</span>
								<small>
									{[
										KIND_LABEL[e.kind],
										e.parent_title && `from ${e.parent_title}`,
										e.inside ? `with ${e.inside} more inside` : null,
										left === 1 ? "1 day left" : `${left} days left`,
									]
										.filter(Boolean)
										.join(" · ")}
								</small>
							</span>
							<button type="button" onClick={() => void run(`/trash/${e.id}/restore`, "POST")}>
								{WORDS.restore}
							</button>
							<DeleteButton
								label={WORDS.deleteNow}
								sureLabel={WORDS.deleteForGood}
								onDelete={() => run(`/trash/${e.id}`, "DELETE")}
							/>
						</li>
					);
				})}
			</ul>
		</>
	);
}
