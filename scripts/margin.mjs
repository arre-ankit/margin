// Shared by backup, restore and publish: talks to Margin's database and files through the cf command.
import { execFile, spawn } from "node:child_process";
import { readFileSync } from "node:fs";
import { open, rename, rm, stat } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

export const ROOT = fileURLToPath(new URL("..", import.meta.url));
export const WEB = join(ROOT, "apps/web");
export const BACKUPS = process.env.MARGIN_BACKUPS ?? join(homedir(), "Margin Backups");
export const BUCKET = "interview-prep-files";
const CF = join(ROOT, "node_modules/.bin/cf");
const run = promisify(execFile);

const config = readFileSync(join(WEB, "cloudflare.config.ts"), "utf8");
const constant = (name) => new RegExp(`const ${name} = "([^"]+)"`).exec(config)?.[1];
export const ONLINE = { name: "online", id: constant("DATABASE_ID"), flags: [] };
export const LOCAL = { name: "local", id: constant("LOCAL_DATABASE_ID"), flags: ["--local"] };

export async function cf(args) {
	try {
		const { stdout } = await run(CF, args, { cwd: WEB, maxBuffer: 512 * 1024 * 1024 });
		return stdout;
	} catch (error) {
		throw new Error(
			`cf ${args.slice(0, 3).join(" ")} failed.\n${error.stderr || error.stdout || error.message}`,
		);
	}
}

/**
 * Runs one statement. Values go separately from the SQL, never pasted into it. The local database only
 * takes text values; number columns turn them back into numbers.
 */
export async function sql(where, text, params = []) {
	const out = await cf([
		"d1",
		"raw",
		where.id,
		...where.flags,
		"--body",
		JSON.stringify({ sql: text, params: params.map(String) }),
	]);
	const [{ results, success }] = JSON.parse(out);
	if (!success) {
		throw new Error(`The ${where.name} database refused a query.`);
	}
	return results.rows.map((row) => Object.fromEntries(results.columns.map((c, i) => [c, row[i]])));
}

/** Streams a stored file to disk. It only takes its real name once it is complete. */
export async function download(where, id, to, size) {
	const part = `${to}.part`;
	const file = await open(part, "w");
	const child = spawn(CF, ["r2", "objects", "get", id, "--bucket-name", BUCKET, ...where.flags], {
		cwd: WEB,
		stdio: ["ignore", file.fd, "pipe"],
	});
	let trouble = "";
	child.stderr.on("data", (d) => (trouble += d));
	const code = await new Promise((done, fail) => child.on("close", done).on("error", fail));
	await file.close();
	const got = (await stat(part)).size;
	if (code !== 0 || got !== size) {
		await rm(part);
		throw new Error(`File ${id} didn't download completely (${got} of ${size} bytes). ${trouble}`);
	}
	await rename(part, to);
}

export async function pool(items, width, job) {
	const queue = [...items];
	await Promise.all(
		Array.from({ length: width }, async () => {
			for (let next = queue.shift(); next !== undefined; next = queue.shift()) {
				await job(next);
			}
		}),
	);
}

export const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;
export const isMain = (url) => process.argv[1] === fileURLToPath(url);
export function fail(error) {
	console.error(`\n✗ ${error.message}`);
	process.exit(1);
}
