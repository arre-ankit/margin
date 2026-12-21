// npm run restore -- <backup folder>            shows what would come back online
// npm run restore -- <backup folder> --yes      puts it back
// Add --local to do either on the local library.
//
// Only adds what's missing. It never changes or removes anything that's there now.
import { existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { BUCKET, cf, fail, isMain, LOCAL, ONLINE, plural, pool, sql } from "./margin.mjs";

const PART = 50_000;

export async function restore(folder, where, { apply }) {
	const file = join(folder, "margin.sqlite");
	if (!existsSync(file)) {
		throw new Error(`There's no backup in ${folder}.`);
	}
	const store = join(dirname(folder), "files");
	const db = new DatabaseSync(file, { readOnly: true });
	const saved = (table) => db.prepare(`SELECT * FROM ${table}`).all();
	const now = async (table, key) =>
		new Set((await sql(where, `SELECT ${key} AS k FROM ${table}`)).map((r) => r.k));

	const here = await now("entries", "id");
	const all = saved("entries").filter((e) => !here.has(e.id));
	// Parents first, since a note can't go back before the page it sits in.
	const entries = [];
	const ready = new Set(here);
	for (let left = all; left.length;) {
		const next = left.filter((e) => !e.parent_id || ready.has(e.parent_id));
		if (!next.length) {
			throw new Error("This backup has notes whose page is missing. Nothing was changed.");
		}
		next.forEach((e) => ready.add(e.id));
		entries.push(...next);
		left = left.filter((e) => !ready.has(e.id));
	}
	// Only files of entries that come back. A newer picture on an existing note stays as it is.
	const back = new Set(entries.map((e) => e.id));
	const files = saved("files").filter((f) => back.has(f.entry_id));
	const gone = files.filter((f) => !existsSync(join(store, f.id)));
	if (gone.length) {
		throw new Error(`${plural(gone.length, "file")} missing from ${store}. Nothing was changed.`);
	}
	const links = saved("links").filter(
		(l) => (back.has(l.a) || back.has(l.b)) && ready.has(l.a) && ready.has(l.b),
	);
	const topics = saved("topics");
	db.close();
	if (!apply) {
		return { entries, files, links };
	}
	// Files go up first, so a note never comes back without its picture.
	await pool(files, 4, (f) =>
		cf([
			"r2",
			"objects",
			"put",
			f.id,
			"--bucket-name",
			BUCKET,
			"--file",
			join(store, f.id),
			"--content-type",
			f.mime,
			...where.flags,
		]),
	);
	const columns = new Set(
		(await sql(where, "SELECT name FROM pragma_table_info('entries')")).map((r) => r.name),
	);
	const put = async (table, list, keep = () => true) => {
		for (const row of list) {
			const pairs = Object.entries(row).filter(([k, v]) => v !== null && keep(k));
			const values = [];
			const slots = [];
			for (const [column, value] of pairs) {
				if (String(value).length <= PART) {
					values.push(value);
					slots.push("?");
					continue;
				}
				// Too long for one command: send it in parts, then join them in the same step that adds the row.
				const key = `${row.id}/${column}`;
				await sql(where, "DELETE FROM restore_parts WHERE key = ?", [key]);
				for (let i = 0; i * PART < value.length; i++) {
					await sql(where, "INSERT INTO restore_parts (key, n, part) VALUES (?, ?, ?)", [
						key,
						i,
						value.slice(i * PART, (i + 1) * PART),
					]);
				}
				values.push(key);
				slots.push(
					"(SELECT group_concat(part, '') FROM (SELECT part FROM restore_parts WHERE key = ? ORDER BY n))",
				);
			}
			await sql(
				where,
				`INSERT OR IGNORE INTO ${table} (${pairs.map(([k]) => k).join(", ")}) VALUES (${slots.join(", ")})`,
				values,
			);
		}
	};
	await sql(where, "CREATE TABLE IF NOT EXISTS restore_parts (key TEXT, n INTEGER, part TEXT)");
	await put("topics", topics);
	await put("entries", entries, (k) => columns.has(k));
	await put("files", files);
	await put("links", links);
	await sql(where, "DROP TABLE restore_parts");
	const after = await now("entries", "id");
	const failed = entries.filter((e) => !after.has(e.id));
	if (failed.length) {
		throw new Error(
			`${plural(failed.length, "entry")} didn't come back. It's safe to run this again.`,
		);
	}
	return { entries, files, links };
}

if (isMain(import.meta.url)) {
	const folder = process.argv.slice(2).find((a) => !a.startsWith("--"));
	const where = process.argv.includes("--local") ? LOCAL : ONLINE;
	const apply = process.argv.includes("--yes");
	(async () => {
		if (!folder) {
			throw new Error('Say which backup: npm run restore -- "<backup folder>"');
		}
		const { entries, files, links } = await restore(resolve(folder), where, { apply });
		console.log(
			`${apply ? "✓ Restored" : "Would restore"} ${plural(entries.length, "item")}, ${plural(files.length, "file")}, ${plural(links.length, "link")} to the ${where.name} library.`,
		);
		if (!apply && entries.length) {
			console.log("Nothing changed yet. Run it again with --yes to do it.");
		}
	})().catch(fail);
}
