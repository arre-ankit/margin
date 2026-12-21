import { cloudflareTest, readD1Migrations } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vite-plus";

const migrations = await readD1Migrations("migrations");

export default defineConfig({
	plugins: [cloudflareTest({ config: true })],
	test: { include: ["test/**/*.test.ts"], provide: { migrations } },
});
