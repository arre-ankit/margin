import { expect, it } from "vite-plus/test";
import { fromCatalogue, fromOpenLibrary, pickRecord, rank } from "../server/books.ts";

// Real entries from the two catalogues.
it("reads a librarian's list with parts", () => {
	expect(
		fromCatalogue(
			"Part 1. Foundations of data systems.  Reliable, scalable, and maintainable applications -- Data models and query languages -- Storage and retrieval -- Part 2. Distributed data.  Replication -- Partitioning -- Part 3. Derived data.  Batch processing -- The future of data systems.",
		),
	).toEqual([
		"Reliable, scalable, and maintainable applications",
		"Data models and query languages",
		"Storage and retrieval",
		"Replication",
		"Partitioning",
		"Batch processing",
		"The future of data systems",
	]);
	expect(
		fromCatalogue(
			"The fundamentals of machine learning. The machine learning landscape ; Classification -- Neural networks and deep learning. Introduction to artificial neural networks with Keras ; Training deep neural networks -- Afterword: Bringing it all together.",
		),
	).toEqual([
		"The machine learning landscape",
		"Classification",
		"Introduction to artificial neural networks with Keras",
		"Training deep neural networks",
	]);
	expect(fromCatalogue("v. [1] Perakim 1-14")).toEqual([]);
});

it("finds the chapters among Open Library's sections and swapped columns", () => {
	const row = (level: number, label: string, title: string) => ({ level, label, title });
	expect(
		fromOpenLibrary([
			row(0, "", "Foreword"),
			row(0, "Chapter 1", "Clean Code"),
			row(1, "", "Bad Code"),
			row(0, "Chapter 2", "Meaningful Names"),
			row(0, "Chapter 3", "Functions"),
		]),
	).toEqual(["Clean Code", "Meaningful Names", "Functions"]);
	expect(
		fromOpenLibrary([
			row(1, "Preface", "10"),
			row(2, "Who This Book Is For", "18"),
			row(1, "1. Introduction to Building AI Applications", "31"),
			row(1, "2. Understanding Foundation Models", "49"),
			row(1, "3. Evaluation Methodology", "113"),
		]),
	).toEqual([
		"Introduction to Building AI Applications",
		"Understanding Foundation Models",
		"Evaluation Methodology",
	]);
});

it("uses the newest edition of the right book", () => {
	const record = (title: string, year: number, toc: string) =>
		`<zs:recordData><record><controlfield tag="008">123456s${year}</controlfield><datafield tag="245"><subfield code="a">${title}</subfield></datafield><datafield tag="505"><subfield code="a">${toc}</subfield></datafield></record></zs:recordData>`;
	const xml = [
		record("The clean coder :", 2024, "Wrong -- Book -- Entirely"),
		record("Effective Java /", 2008, "Generics -- Methods -- Concurrency"),
		record("Effective Java /", 2018, "Generics -- Lambdas &amp; streams -- Concurrency"),
	].join("");
	expect(pickRecord(xml, "Effective Java: Third Edition")).toEqual([
		"Generics",
		"Lambdas & streams",
		"Concurrency",
	]);
	expect(pickRecord(xml, "Something else")).toEqual([]);
});

it("cleans up a pasted contents page", async () => {
	const { chapterLines } = await import("../client/chapters.ts");
	expect(
		chapterLines(
			"1. Scale From Zero to Millions of Users ..... 5\nChapter 2: Back-of-the-Envelope Estimation\t33\n\n• 3D rendering\n2001: a retrospective",
		),
	).toEqual([
		"Scale From Zero to Millions of Users",
		"Back-of-the-Envelope Estimation",
		"3D rendering",
		"2001: a retrospective",
	]);
});

it("keeps only books that match what was typed, best first", () => {
	const book = (title: string, author: string) => ({
		key: title,
		title,
		author,
		year: null,
		cover: null,
	});
	const books = [
		book("Research Design", "John Creswell"),
		book("The clean coder", "Robert C. Martin"),
		book("Clean Code", "Robert C. Martin"),
		book("Clean Code: a handbook", "Robert C. Martin"),
	];
	expect(rank(books, ["clean", "co"]).map((b) => b.title)).toEqual([
		"Clean Code",
		"The clean coder",
	]);
	expect(rank(books, ["martin", "clean", "code"]).map((b) => b.title)).toEqual([
		"The clean coder",
		"Clean Code",
	]);
	expect(rank(books, ["zebra"])).toEqual([]);
});
