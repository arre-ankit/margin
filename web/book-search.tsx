import { useEffect, useRef, useState } from "react";
import { api } from "./api.ts";

type Book = {
	key: string;
	title: string;
	author: string;
	year: number | null;
	cover: number | null;
};

/** Type a title, pick the book, and the rest fills itself in. Everything can still be changed. */
export function BookFields() {
	const [title, setTitle] = useState("");
	const [author, setAuthor] = useState("");
	const [cover, setCover] = useState<number | null>(null);
	const [chapters, setChapters] = useState("");
	const [found, setFound] = useState<Book[]>([]);
	const [status, setStatus] = useState("");
	const [note, setNote] = useState("");
	const picked = useRef("");
	const latest = useRef(0);

	useEffect(() => {
		const q = title.trim();
		const turn = ++latest.current;
		if (q.length < 3 || q === picked.current) {
			setFound([]);
			setStatus("");
			return;
		}
		const timer = setTimeout(() => {
			setStatus("Searching…");
			api<Book[]>(`/books?q=${encodeURIComponent(q)}`).then(
				(books) => {
					if (turn === latest.current) {
						setFound(books);
						setStatus(books.length ? "" : "No match. You can still type the details yourself.");
					}
				},
				(e: Error) => turn === latest.current && setStatus(e.message),
			);
		}, 400);
		return () => clearTimeout(timer);
	}, [title]);

	const pick = (book: Book) => {
		picked.current = book.title;
		setTitle(book.title);
		setAuthor(book.author);
		setCover(book.cover);
		setFound([]);
		setStatus("");
		setChapters("");
		setNote("Looking for the chapters…");
		const query = new URLSearchParams({ title: book.title, author: book.author });
		api<{ chapters: string[]; source: string | null }>(`/books/${book.key}/chapters?${query}`)
			.then((r) => {
				if (picked.current !== book.title) {
					return;
				}
				// Don't write over chapters typed or pasted while waiting.
				setChapters((now) => now || r.chapters.join("\n"));
				setNote(
					r.source
						? `Found ${r.chapters.length} chapters in ${r.source === "Open Library" ? r.source : `the ${r.source}`}. Check them against your edition.`
						: "No free chapter list for this one. Paste the contents page here, one chapter per line.",
				);
			})
			.catch((e: Error) => setNote(e.message));
	};

	return (
		<>
			<label>
				Title
				<input
					name="main"
					required
					autoFocus
					autoComplete="off"
					placeholder="Start typing to search"
					value={title}
					onChange={(e) => {
						if (picked.current) {
							picked.current = "";
							setCover(null);
						}
						setTitle(e.target.value);
					}}
				/>
			</label>
			{status && (
				<p className="muted" role="status">
					{status}
				</p>
			)}
			{found.length > 0 && (
				<ul className="links books-found" aria-label="Books found">
					{found.map((b) => (
						<li key={b.key}>
							<button type="button" className="link-row" onClick={() => pick(b)}>
								{b.cover ? (
									<img src={`https://covers.openlibrary.org/b/id/${b.cover}-S.jpg`} alt="" />
								) : (
									<span className="no-cover" />
								)}
								<span className="link-text">
									<span className="name">{b.title}</span>
									<small>{[b.author, b.year].filter(Boolean).join(" · ")}</small>
								</span>
							</button>
						</li>
					))}
				</ul>
			)}
			<label>
				Author
				<input name="author" value={author} onChange={(e) => setAuthor(e.target.value)} />
			</label>
			<input type="hidden" name="cover" value={cover ?? ""} />
			<label>
				Chapters, one per line
				<textarea
					name="chapters"
					rows={4}
					value={chapters}
					placeholder="Optional. You can add or change them later."
					onChange={(e) => setChapters(e.target.value)}
				/>
			</label>
			{note && (
				<p className="muted" role="status">
					{note}
				</p>
			)}
		</>
	);
}
