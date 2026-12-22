import shared from "../../../packages/words/words.json";

/** The words both apps use. The Mac app is built from the same file. */
export const {
	kinds: KINDS,
	stages: STAGES,
	watch: WATCH,
	results: RESULTS,
	finds: FINDS,
	words: WORDS,
} = shared;

/** Where you are with a video. */
export const watchOf = (e: { meta: { watch?: string } }) =>
	WATCH.find((w) => w.id === e.meta.watch) ?? WATCH[0];
