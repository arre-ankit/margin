// npm run publish -- "what changed"    publishes this version to the real Margin
// npm run publish -- --check           does every check and a backup, but publishes nothing
import { execFile } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { promisify } from "node:util";
import { backup } from "./backup.mjs";
import { cf, fail, isMain, ONLINE, plural, ROOT, sql, WEB } from "./margin.mjs";

const run = promisify(execFile);
const SECRETS = ".env.production.local";
const ADDRESS = /app\.margin\.capture (https:\/\/[\w.-]+)/.exec(
	readFileSync(join(ROOT, "apps/mac/build.sh"), "utf8"),
)[1];
// Study material kept in this folder. It isn't part of the app, so it never holds up or joins a publish.
const APP = ["--", ".", ":!ddia", ":!skills"];

async function sh(command, args, cwd = ROOT) {
	try {
		return (await run(command, args, { cwd, maxBuffer: 64 * 1024 * 1024 })).stdout.trim();
	} catch (error) {
		throw new Error(
			`${command} ${args.join(" ")} failed.\n${`${error.stdout}\n${error.stderr}`.trim().split("\n").slice(-25).join("\n")}`,
		);
	}
}
const step = (text) => console.log(`\n${text}`);
const done = (text) => console.log(`  ✓ ${text}`);

/** Changes to how notes are stored may add things. Anything that could lose or rewrite notes is refused. */
export function risky(text) {
	const code = text
		.replace(/--.*$/gm, "")
		.replace(/\/\*[\s\S]*?\*\//g, "")
		.replace(/'(?:[^']|'')*'/g, "''")
		// A trigger's body runs later, when a note changes, not when the change is published.
		.replace(/\bCREATE\s+(?:TEMP\s+|TEMPORARY\s+)?TRIGGER\b[\s\S]*?\bEND\s*;/gi, "");
	const found =
		/\b(DROP\s+(?:TABLE|COLUMN|VIEW|TRIGGER|INDEX)|DROP|RENAME|DELETE\s+FROM|UPDATE|REPLACE\s+INTO|INSERT\s+OR\s+REPLACE|writable_schema)\b/i.exec(
			code,
		);
	return found?.[0].replace(/\s+/g, " ").toUpperCase() ?? null;
}

async function pendingChanges() {
	const applied = new Set((await sql(ONLINE, "SELECT name FROM d1_migrations")).map((r) => r.name));
	return readdirSync(join(WEB, "migrations"))
		.filter((f) => f.endsWith(".sql") && !applied.has(f))
		.sort();
}

async function savedIds() {
	return new Set((await sql(ONLINE, "SELECT id FROM entries")).map((r) => r.id));
}

async function publish({ message, checkOnly }) {
	step("1. Is everything ready?");
	if (!existsSync(join(WEB, SECRETS))) {
		throw new Error(`apps/web/${SECRETS} is missing, so the passcode can't be sent.`);
	}
	const signedIn = await cf(["auth", "whoami"]).catch(() => "");
	if (!/"authenticated":\s*true/.test(signedIn)) {
		throw new Error("Not signed in to Cloudflare. Run: npx cf auth login");
	}
	const dirty = await sh("git", ["status", "--porcelain", ...APP]);
	if (dirty && !message && !checkOnly) {
		throw new Error(
			'There are unsaved code changes. Say what changed: npm run publish -- "what changed"',
		);
	}
	const pending = await pendingChanges();
	for (const name of pending) {
		const problem = risky(readFileSync(join(WEB, "migrations", name), "utf8"));
		if (problem) {
			throw new Error(
				`apps/web/migrations/${name} uses ${problem}, which could lose or change your notes. Storage changes may only add things.`,
			);
		}
	}
	done(
		pending.length
			? `Storage changes only add things: ${pending.join(", ")}`
			: "No storage changes",
	);

	step("2. Does it work?");
	await Promise.all([
		sh("npm", ["run", "check"]).then(() => done("Code checks")),
		sh("npm", ["test"]).then(() => done("Website and server tests")),
		sh("swift", ["test"], join(ROOT, "packages/engine")).then(() => done("Shared engine tests")),
		sh("swift", ["test"], join(ROOT, "apps/mac")).then(() => done("Mac app tests")),
	]);
	await cf(["deploy", "--dry-run"]);
	done("It builds");

	step("3. Back up your real notes");
	const saved = await backup(ONLINE);
	done(
		`${plural(saved.counts.entries, "item")} and ${plural(saved.counts.files, "file")} in ${saved.folder}`,
	);
	if (checkOnly) {
		console.log("\n✓ Ready to publish. Nothing online was changed.");
		return;
	}

	const before = await savedIds();
	if (dirty) {
		await sh("git", ["add", "-A", ...APP]);
		await sh("git", ["commit", "-m", message]);
	}
	step("4. Publish");
	try {
		if (pending.length) {
			await cf(["d1", "migrations", "apply", ONLINE.id]);
			done("Storage updated");
		}
		await cf(["deploy", "--secrets-file", SECRETS]);
		done(ADDRESS);

		step("5. Are your notes still there?");
		const after = await savedIds();
		// Something deleted for good in these few seconds would show up here too, so say so rather than guess.
		const lost = [...before].filter((id) => !after.has(id));
		if (lost.length) {
			throw new Error(
				`${plural(lost.length, "item")} that existed before publishing can't be found.`,
			);
		}
		done(`All ${before.size} items`);
		// A new address can take a few minutes to spread, which isn't a problem with what was published.
		let answers = null;
		for (let wait = 0; !answers && wait < 12; wait++) {
			answers = await Promise.all([fetch(ADDRESS), fetch(`${ADDRESS}/api/session`)]).catch(
				() => null,
			);
			if (!answers) {
				await new Promise((next) => setTimeout(next, 5000));
			}
		}
		if (answers) {
			const [page, api] = answers;
			if (!page.ok || api.status !== 401) {
				throw new Error(
					`The website isn't answering as it should (${page.status}, ${api.status}).`,
				);
			}
			done("The website opens, and is still locked");
		} else {
			console.log(
				`  ! ${ADDRESS} can't be reached from this Mac yet. Check it again in a few minutes.`,
			);
		}
	} catch (error) {
		throw new Error(
			`${error.message}\n\nYour notes are safe in this backup:\n  ${saved.folder}\nTo see what it would put back:\n  npm run restore -- "${saved.folder}"`,
		);
	}
	await sh("git", [
		"tag",
		`published-${new Date().toISOString().slice(0, 19).replaceAll(":", "-")}`,
	]);

	step("6. Update the Mac app");
	await sh("./build.sh", ["prod"], join(ROOT, "apps/mac"));
	const installed = "/Applications/Margin.app";
	if (existsSync(installed)) {
		await sh("ditto", [join(ROOT, "apps/mac/build/Margin.app"), `${installed}.new`]);
		await sh("rm", ["-rf", installed]);
		await sh("mv", [`${installed}.new`, installed]);
	}
	done("Quit and reopen Margin to use the new version");
	console.log("\n✓ Published.");
}

if (isMain(import.meta.url)) {
	const args = process.argv.slice(2);
	const message = args.filter((a) => !a.startsWith("--")).join(" ");
	publish({ message, checkOnly: args.includes("--check") }).catch(fail);
}
