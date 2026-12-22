import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { risky } from "./publish.mjs";

test("storage changes that could lose notes are refused", () => {
	for (const bad of [
		"DROP TABLE entries;",
		"ALTER TABLE entries DROP COLUMN body;",
		"alter table entries rename column body to text;",
		"DELETE FROM links;",
		"UPDATE entries SET body = '';",
		"INSERT OR REPLACE INTO entries (id) VALUES ('a');",
		"CREATE TABLE x (a); -- fine\nDROP\n  TABLE entries;",
	]) {
		assert.notEqual(risky(bad), null, bad);
	}
});

test("storage changes that only add are allowed", () => {
	assert.equal(risky("ALTER TABLE entries ADD COLUMN difficulty TEXT; -- never DROP TABLE"), null);
	assert.equal(risky("INSERT INTO topics (name) VALUES ('DELETE FROM x');"), null);
	for (const file of ["0001_init.sql", "0002_passkeys.sql", "0003_trash.sql"]) {
		assert.equal(
			risky(readFileSync(new URL(`../apps/web/migrations/${file}`, import.meta.url), "utf8")),
			null,
			file,
		);
	}
});
