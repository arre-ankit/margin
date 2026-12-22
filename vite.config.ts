import workersLint from "@cloudflare/oxlint-config/vite-plus";
import { cloudflare } from "@cloudflare/vite-plugin";
import react from "@vitejs/plugin-react";
import { defineConfig } from "vite-plus";

export default defineConfig({
	plugins: [react(), cloudflare()],
	// ddia/ holds your own study material, so the formatter leaves it alone.
	fmt: {
		useTabs: true,
		ignorePatterns: ["ddia/**", "skills/**", "engine/**", "mac/**", "ios/**", "public/pdfjs/**"],
	},
	lint: {
		extends: [workersLint],
		env: workersLint.env,
		ignorePatterns: [
			...(workersLint.ignorePatterns ?? []),
			"public/**",
			"ddia/**",
			"skills/**",
			"engine/**",
			"mac/**",
			"ios/**",
			"scripts/**",
		],
		options: { typeAware: true, typeCheck: true },
		// Style-only rules that fight ordinary React and Hono code. Correctness rules stay on.
		rules: {
			"typescript/no-non-null-assertion": "off",
			"typescript/no-unsafe-type-assertion": "off",
			"typescript/use-unknown-in-catch-callback-variable": "off",
			"unicorn/consistent-function-scoping": "off",
			"unicorn/catch-error-name": "off",
			"react/set-state-in-effect": "off",
			"react/refs": "off",
			"eslint/no-promise-executor-return": "off",
			"@nkzw/no-instanceof": "off",
			"quality/no-array-filter-map": "off",
			"unicorn/no-array-fill-with-reference-type": "off",
			"typescript/array-type": "off",
		},
		overrides: [
			{
				// `import * as entrypoint` lets defineConfig infer the Worker's types.
				// cf only reads the entrypoint's path and doesn't load the module.
				files: ["cloudflare.config.ts", "web/pdf.tsx"],
				rules: { "import/no-namespace": "off" },
			},
			{
				// Workers Logs captures console output from the Worker.
				files: ["src/**"],
				rules: {
					"no-console": ["error", { allow: ["log", "warn", "error"] }],
				},
			},
		],
	},
});
