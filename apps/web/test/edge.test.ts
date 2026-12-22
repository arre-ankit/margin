import { expect, it } from "vite-plus/test";
import type { Entry } from "../client/api.ts";
import { edgeOf, rowsOf } from "../client/edge.ts";

const entry = (id: string, more: Partial<Entry>): Entry => ({
	id,
	kind: "snippet",
	parent_id: null,
	topic: null,
	title: "",
	body: "",
	extra: "",
	meta: {},
	position: 0,
	created_at: 1,
	files: [],
	parent_title: null,
	parent_kind: null,
	grand_title: null,
	links: 0,
	snippets: 0,
	...more,
});
const chapter = (id: string, position: number, startPage?: number) =>
	entry(id, { kind: "chapter", position, meta: startPage ? { startPage } : {} });

it("makes longer chapters thicker when every chapter says where it starts", () => {
	const spans = edgeOf([chapter("b", 2, 41), chapter("a", 1, 1)]);
	expect(spans.map((s) => [s.chapter.id, s.share])).toEqual([
		["a", 40 / 61],
		["b", 21 / 61],
	]);
});

it("makes chapters equal when pages aren't known", () => {
	expect(edgeOf([chapter("a", 1), chapter("b", 2, 9)])[0].share).toBe(0.5);
	expect(edgeOf([])).toEqual([]);
});

it("starts another row before a chapter has to lose its name", () => {
	const twelve = Array.from({ length: 12 }, (_, i) => i);
	const sizes = (width: number) => rowsOf(twelve, width).map((r) => r.length);
	expect(sizes(1008)).toEqual([12]);
	expect(sizes(960)).toEqual([6, 6]);
	expect(sizes(340)).toEqual([4, 4, 4]);
	expect(sizes(20)).toHaveLength(12);
});
