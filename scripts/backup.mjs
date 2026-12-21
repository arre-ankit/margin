// npm run backup            copies the online library to ~/Margin Backups
// npm run backup -- --local copies the local one instead
import { existsSync } from "node:fs";
import { mkdir, rename, rm, stat, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { BACKUPS, download, fail, isMain, LOCAL, ONLINE, plural, pool, sql } from "./margin.mjs";

// Sign-in keys are left out on purpose: a backup should hold your notes, not a way into Margin.
const TABLES = ["topics", "entries", "files", "links"];
const PAGE = 100;

async function rows(where, table) {
	const all = [];
	for (let last = -1; ;) {
		const page = await sql(
			where,
			`SELECT rowid AS _row, * FROM ${table} WHERE rowid > ? ORDER BY rowid LIMIT ${PAGE}`,
			[last],
		);
		all.push(...page);
		if (page.length < PAGE) {
			return all;
		}
		last = page.at(-1)._row;
	}
}

export async function backup(where) {
	const home = join(BACKUPS, where.name);
	const store = join(home, "files");
	const stamp = new Date().toISOString().slice(0, 19).replaceAll(":", "-");
	const folder = join(home, stamp);
	const draft = `${folder}.unfinished`;
	await mkdir(store, { recursive: true });
	await mkdir(draft, { recursive: true });
	try {
		const tables = `SELECT name, sql FROM sqlite_master WHERE type = 'table' AND name IN (${TABLES.map(() => "?").join(", ")})`;
		const schema = await sql(where, tables, TABLES);
		if (schema.length !== TABLES.length) {
			throw new Error(
				`The ${where.name} database is missing tables, so there's nothing safe to back up.`,
			);
		}
		const db = new DatabaseSync(join(draft, "margin.sqlite"));
		db.exec("PRAGMA foreign_keys = OFF");
		const counts = {};
		const copy = {};
		for (const { name, sql: create } of schema.sort(
			(a, b) => TABLES.indexOf(a.name) - TABLES.indexOf(b.name),
		)) {
			db.exec(create);
			copy[name] = await rows(where, name);
			counts[name] = copy[name].length;
			db.exec("BEGIN");
			for (const { _row, ...row } of copy[name]) {
				const columns = Object.keys(row);
				db.prepare(
					`INSERT INTO ${name} (rowid, ${columns.join(", ")}) VALUES (?, ${columns.map(() => "?").join(", ")})`,
				).run(_row, ...Object.values(row));
			}
			db.exec("COMMIT");
		}
		// Every note has to be readable from the copy, not just sent to it.
		const health = db.prepare("PRAGMA integrity_check").get().integrity_check;
		const lost = TABLES.filter(
			(t) => db.prepare(`SELECT count(*) AS n FROM ${t}`).get().n !== counts[t],
		);
		const loose = db.prepare("PRAGMA foreign_key_check").all().length;
		db.close();
		if (health !== "ok" || lost.length || loose) {
			throw new Error(
				`The copy didn't check out (${health}, ${lost.join(", ") || "counts match"}, ${loose} loose rows). Try again.`,
			);
		}
		// A file's contents never change, so each one is downloaded once and shared by every backup.
		const have = async (f) =>
			existsSync(join(store, f.id)) && (await stat(join(store, f.id))).size === f.size;
		const missing = [];
		for (const f of copy.files) {
			if (!(await have(f))) {
				missing.push(f);
			}
		}
		await pool(missing, 4, (f) => download(where, f.id, join(store, f.id), f.size));
		await writeFile(
			join(draft, "summary.json"),
			`${JSON.stringify({ from: where.name, at: new Date().toISOString(), counts }, null, "\t")}\n`,
		);
		await rename(draft, folder);
		return { folder, counts, downloaded: missing.length };
	} catch (error) {
		await rm(draft, { recursive: true, force: true });
		throw error;
	}
}

if (isMain(import.meta.url)) {
	const where = process.argv.includes("--local") ? LOCAL : ONLINE;
	console.log(`Backing up the ${where.name} library…`);
	backup(where).then(({ folder, counts, downloaded }) => {
		console.log(
			`✓ ${plural(counts.entries, "item")}, ${plural(counts.links, "link")}, ${plural(counts.files, "file")} (${downloaded} new)`,
		);
		console.log(`  ${folder}`);
	}, fail);
}
