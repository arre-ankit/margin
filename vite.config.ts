import { defineConfig } from "vite-plus";

// Formatting for the whole project. The website has its own settings in apps/web.
export default defineConfig({
	fmt: {
		useTabs: true,
		// Swift has its own style, and ddia/ and skills/ are study files that aren't part of Margin.
		ignorePatterns: [
			"ddia/**",
			"skills/**",
			"apps/mac/**",
			"apps/ios/**",
			"packages/engine/**",
			"**/public/pdfjs/**",
		],
	},
});
