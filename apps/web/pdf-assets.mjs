// pdf.js loads fonts, character maps and image decoders on demand. Copy them where the app can serve them.
import { cp } from "node:fs/promises";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";

const from = dirname(createRequire(import.meta.url).resolve("pdfjs-dist/package.json"));
for (const dir of ["cmaps", "standard_fonts", "wasm", "iccs"]) {
	await cp(join(from, dir), join(import.meta.dirname, "public/pdfjs", dir), { recursive: true });
}
