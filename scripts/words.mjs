// The website reads packages/words/words.json directly. This writes the same words as Swift for the Mac and iPhone apps.
// npm run words
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { isMain, ROOT } from "./margin.mjs";

export const SWIFT = join(ROOT, "packages/engine/Shared/Words.swift");
export const SITES = join(ROOT, "packages/engine/Core/Sites.swift");
const text = (s) => JSON.stringify(s);

export function swift() {
	const { kinds, stages, watch, results, finds, words } = JSON.parse(
		readFileSync(join(ROOT, "packages/words/words.json"), "utf8"),
	);
	return `// Made from packages/words/words.json by \`npm run words\`. Change the words there, not here.
enum Words {
	static let kinds: [String: (one: String, many: String, empty: String)] = [
${Object.entries(kinds)
	.map(([id, k]) => `\t\t${text(id)}: (${text(k.one)}, ${text(k.many)}, ${text(k.empty)}),`)
	.join("\n")}
	]
	static let stages: [(id: String, label: String, hint: String, code: Bool)] = [
${stages.map((s) => `\t\t(${text(s.id)}, ${text(s.label)}, ${text(s.hint)}, ${s.code}),`).join("\n")}
	]
	static let watch: [(id: String, label: String)] = [
${watch.map((w) => `\t\t(${text(w.id)}, ${text(w.label)}),`).join("\n")}
	]
	static let results: [(id: String, label: String, days: [Int])] = [
${results.map((r) => `\t\t(${text(r.id)}, ${text(r.label)}, [${r.days.join(", ")}]),`).join("\n")}
	]
	/// Why you kept a find, each with the color of its ribbon.
	static let finds: [(id: String, one: String, many: String, color: UInt32)] = [
${finds.map((f) => `\t\t(${text(f.id)}, ${text(f.one)}, ${text(f.many)}, 0x${f.color.slice(1).toUpperCase()}),`).join("\n")}
	]
${Object.entries(words)
	.map(([id, w]) => `\tstatic let \`${id}\` = ${text(w)}`)
	.join("\n")}
}
`;
}

/** The sites each kind of find comes from. */
export function sites() {
	const { finds } = JSON.parse(readFileSync(join(ROOT, "packages/words/words.json"), "utf8"));
	return `// Made from packages/words/words.json by \`npm run words\`. Change the sites there, not here.
enum Sites {
	static let all: [(find: String, hosts: [String])] = [
${finds
	.filter((f) => f.sites.length)
	.map((f) => `\t\t(${text(f.id)}, [${f.sites.map(text).join(", ")}]),`)
	.join("\n")}
	]
}
`;
}

if (isMain(import.meta.url)) {
	writeFileSync(SWIFT, swift());
	writeFileSync(SITES, sites());
	console.log("✓ The Mac and iPhone apps have the current words");
}
