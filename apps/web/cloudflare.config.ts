import { bindings, defineConfig, triggers } from "cf/config";
import * as entrypoint from "./server/index.ts" with { type: "cf-worker" };

// Filled in once by `cf d1 create interview-prep` (see CONTRIBUTING.md). Local data uses its own id.
const DATABASE_ID = "6bcfaee3-510e-416b-a5ab-4de1f878bea5";
const LOCAL_DATABASE_ID = "00000000-0000-4000-8000-000000000001";

export default defineConfig(({ mode }) => {
	// Workers AI and Vectorize only exist in the cloud. Locally the app falls back to
	// keyword search, so it runs without signing in. `npm run dev:ai` turns them on.
	const ai = mode === "production" || mode === "ai";
	return {
		worker: {
			name: "interview-prep",
			compatibilityDate: "2026-12-16",
			entrypoint,
			// Face ID is tied to the address, so extra preview addresses stay off.
			domains: ["notes.ankitkr.com"],
			// The first address. Turn it off once every device uses the new one.
			workersDev: true,
			previewUrls: false,
			assets: { notFoundHandling: "single-page-application", runWorkerFirst: ["/api/*"] },
			observability: {
				enabled: true,
				logs: { enabled: true },
				traces: { enabled: true, headSamplingRate: 0.05 },
				issues: { enabled: true },
			},
			triggers: [
				// ankitkr.com's own site has a route covering every subdomain, and routes beat custom
				// domains. The most specific route wins, so this keeps notes. pointed at Margin.
				triggers.fetch({ pattern: "notes.ankitkr.com/*", zone: "ankitkr.com" }),
				// Every night, remove what has been in the trash for 30 days.
				triggers.scheduled({ schedule: "0 21 * * *" }),
			],
			env: {
				DB: bindings.d1({
					name: "interview-prep",
					...(mode === "production"
						? DATABASE_ID && { id: DATABASE_ID }
						: { id: LOCAL_DATABASE_ID }),
				}),
				FILES: bindings.r2({ name: "interview-prep-files" }),
				// `cf dev --mode locked` tries the lock screen locally, with APP_PASSCODE in .env.locked.
				APP_PASSCODE: (mode === "production" || mode === "locked") && bindings.secret(),
				AI: ai && bindings.ai({ dev: { remote: true } }),
				VECTORS:
					ai && bindings.vectorize({ name: "interview-prep-entries", dev: { remote: true } }),
			},
		},
	};
});
