// pdf.js loads fonts, character maps and image decoders on demand. Copy them where the app can serve them.
import { cp } from "node:fs/promises";

for (const dir of ["cmaps", "standard_fonts", "wasm", "iccs"]) {
	await cp(`node_modules/pdfjs-dist/${dir}`, `public/pdfjs/${dir}`, { recursive: true });
}
