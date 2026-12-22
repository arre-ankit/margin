import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { ROOT } from "./margin.mjs";
import { SITES, SWIFT, sites, swift } from "./words.mjs";

test("the Mac app was built from the current words", () => {
	assert.equal(readFileSync(SWIFT, "utf8"), swift(), "Run: npm run words");
	assert.equal(readFileSync(SITES, "utf8"), sites(), "Run: npm run words");
});

test("neither app goes back to an old name for something", () => {
	// Old name, and what to say instead.
	const old = {
		"concepts?": "Page",
		handwriting: "Drawing",
		rename: "Edit",
		privacy: "Security",
		"add a (?:thought|book|video|problem|page)": "New, or Write a note",
		"show older": "Show more",
		clip: "Screenshot",
		"(?:this|unknown kind of|one) entry": "page or note",
		"on the web\\b": "on the website",
	};
	const files = [
		...["apps/web/client", "apps/web/server"].flatMap((d) =>
			readdirSync(join(ROOT, d)).map((f) => join(d, f)),
		),
		...[
			"apps/mac/Sources/MarginCapture",
			"packages/engine/Shared",
			"apps/ios/Margin",
			"apps/ios/Share",
		].flatMap((d) => readdirSync(join(ROOT, d)).map((f) => join(d, f))),
		"packages/words/words.json",
	].filter((f) => /\.(?:tsx?|swift|json)$/.test(f) && !f.endsWith("tsconfig.json"));
	const problems = [];
	for (const file of files) {
		readFileSync(join(ROOT, file), "utf8")
			.split("\n")
			.forEach((line, i) => {
				if (/^\s*(?:\/\/|\*|\/\*)/.test(line)) {
					return;
				}
				// Only what people see: sentences in quotes, and text between tags.
				const seen = [...line.matchAll(/(["'`])((?:\\.|(?!\1).)*)\1/g)].map((m) => m[2]);
				if (/^\s*[A-Z][\w ,.’'…]*$/.test(line)) {
					seen.push(line);
				}
				for (const text of seen.filter((t) => /^[A-Z]/.test(t.trim()) || t.includes(" "))) {
					for (const [name, instead] of Object.entries(old)) {
						if (new RegExp(`\\b${name}\\b`, "i").test(text) && !/className|class /.test(line)) {
							problems.push(`${file}:${i + 1} says "${text.trim()}". Use: ${instead}`);
						}
					}
				}
			});
	}
	assert.deepEqual(problems, []);
});
