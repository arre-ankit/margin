import type { Bindings, EntryRow } from "./types.ts";

export const KEEP_DAYS = 30;
const DAY = 24 * 60 * 60_000;

const BELOW = `WITH RECURSIVE t(id) AS (SELECT ?1 UNION SELECT e.id FROM entries e JOIN t ON e.parent_id = t.id)`;
const ABOVE = `WITH RECURSIVE t(id) AS (SELECT ?1 UNION SELECT e.parent_id FROM entries e JOIN t ON e.id = t.id WHERE e.parent_id IS NOT NULL)`;

/** Move an entry and everything in it to the trash. Things already there keep their own date. */
export async function discard(env: Bindings, id: string): Promise<void> {
	await env.DB.prepare(
		`${BELOW} UPDATE entries SET deleted_at = ?2 WHERE id IN (SELECT id FROM t) AND deleted_at IS NULL`,
	)
		.bind(id, Date.now())
		.run();
}

/**
 * Bring back an entry and whatever was deleted with it. If the page it belongs to is in the trash
 * too, that comes back as well, since otherwise the entry would have nowhere to show up.
 */
export async function restore(env: Bindings, id: string): Promise<boolean> {
	const row = await env.DB.prepare("SELECT deleted_at FROM entries WHERE id = ?")
		.bind(id)
		.first<{ deleted_at: number | null }>();
	if (!row?.deleted_at) {
		return false;
	}
	await env.DB.batch([
		env.DB.prepare(
			`${BELOW} UPDATE entries SET deleted_at = NULL WHERE id IN (SELECT id FROM t) AND deleted_at = ?2`,
		).bind(id, row.deleted_at),
		env.DB.prepare(
			`${ABOVE} UPDATE entries SET deleted_at = NULL WHERE id IN (SELECT id FROM t)`,
		).bind(id),
	]);
	return true;
}

/** The things that were deleted themselves, not everything that went along with them. */
export async function listTrash(env: Bindings): Promise<Array<EntryRow>> {
	const { results } = await env.DB.prepare(
		`SELECT e.*, p.title AS parent_title, p.kind AS parent_kind,
			(WITH RECURSIVE t(id) AS (SELECT e.id UNION SELECT c.id FROM entries c JOIN t ON c.parent_id = t.id WHERE c.deleted_at = e.deleted_at)
				SELECT count(*) - 1 FROM t) AS inside
			FROM entries e LEFT JOIN entries p ON p.id = e.parent_id
			WHERE e.deleted_at IS NOT NULL AND (p.id IS NULL OR p.deleted_at IS NOT e.deleted_at)
			ORDER BY e.deleted_at DESC LIMIT 500`,
	).all<EntryRow>();
	return results;
}

/** Remove for real. Only ever touches things already in the trash. */
export async function destroy(env: Bindings, roots: Array<string>): Promise<void> {
	for (const root of roots) {
		const { results } = await env.DB.prepare(
			`${BELOW} SELECT e.id, e.deleted_at, f.id AS file FROM entries e JOIN t ON t.id = e.id LEFT JOIN files f ON f.entry_id = e.id`,
		)
			.bind(root)
			.all<{ id: string; deleted_at: number | null; file: string | null }>();
		if (!results.length || results.some((r) => r.deleted_at === null)) {
			continue;
		}
		const ids = [...new Set(results.map((r) => r.id))];
		const files = results.flatMap((r) => r.file ?? []);
		await env.DB.prepare(
			"DELETE FROM entries WHERE id IN (SELECT value FROM json_each(?)) AND deleted_at IS NOT NULL",
		)
			.bind(JSON.stringify(ids))
			.run();
		for (let i = 0; i < files.length; i += 1000) {
			await env.FILES.delete(files.slice(i, i + 1000));
		}
		for (let i = 0; env.VECTORS && i < ids.length; i += 100) {
			await env.VECTORS.deleteByIds(ids.slice(i, i + 100));
		}
	}
}

/** Runs once a day. */
export async function emptyOld(env: Bindings, now = Date.now()): Promise<void> {
	const { results } = await env.DB.prepare(
		"SELECT id FROM entries WHERE deleted_at < ? ORDER BY deleted_at LIMIT 500",
	)
		.bind(now - KEEP_DAYS * DAY)
		.all<{ id: string }>();
	await destroy(
		env,
		results.map((r) => r.id),
	);
}
