import { fileUrl } from "./api.ts";
import type { Entry } from "./api.ts";

/** A book's own cover: from its PDF, from Open Library, or typed. `small` puts the picture on the typed one. */
export function Cover({ e, small = false }: { e: Entry; small?: boolean }) {
	const src =
		fileUrl(e, "media") ??
		(e.meta.cover && `https://covers.openlibrary.org/b/id/${Number(e.meta.cover)}-L.jpg`);
	return (
		<span className={`cover ${small ? "cover-small" : ""}`}>
			{/* Typed, until the picture arrives, or for good when there isn't one. */}
			<span className="plain-cover" aria-hidden="true">
				{e.title}
			</span>
			{src && <img src={src} alt="" loading="lazy" onError={(x) => x.currentTarget.remove()} />}
		</span>
	);
}
