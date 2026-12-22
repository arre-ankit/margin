import { RESULTS } from "./words.ts";

/** When a try was, and how it went: one of the results in words.json. */
export type Try = [at: number, result: string];

export const resultOf = (id: string | undefined) => RESULTS.find((r) => r.id === id);

/**
 * The day to solve a problem again, or null before the first try. Going the same way on several days
 * in a row moves along that result's days; anything else starts over.
 * The Mac and iPhone apps have the same rule in Problems.again.
 */
export function againAt(tries: Array<Try>): Date | null {
	const sorted = [...tries].sort((a, b) => a[0] - b[0]);
	let days: Array<number> = [];
	let step = 0;
	let result = "";
	let last: Date | null = null;
	for (const [at, how] of sorted) {
		const found = resultOf(how);
		if (!found) {
			continue;
		}
		const date = new Date(at);
		if (how !== result) {
			step = 0;
		} else if (date.toDateString() !== last?.toDateString()) {
			step += 1;
		}
		({ days } = found);
		result = how;
		last = date;
	}
	return (
		last &&
		new Date(
			last.getFullYear(),
			last.getMonth(),
			last.getDate() + days[Math.min(step, days.length - 1)],
		)
	);
}

export function isDue(tries: Array<Try> = [], now = new Date()): boolean {
	const at = againAt(tries);
	return at !== null && at <= now;
}

export const day = (d: Date | number) =>
	new Date(d).toLocaleDateString(undefined, {
		day: "numeric",
		month: "short",
		...(new Date(d).getFullYear() !== new Date().getFullYear() && { year: "numeric" }),
	});
