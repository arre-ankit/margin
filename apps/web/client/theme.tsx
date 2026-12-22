import { useEffect, useState } from "react";
import { flushSync } from "react-dom";
import { Icon } from "./icons.tsx";
import { WORDS } from "./words.ts";

const device = () => matchMedia("(prefers-color-scheme: dark)");
const isDark = () =>
	(document.documentElement.dataset.theme ?? (device().matches ? "dark" : "light")) === "dark";

/** Follows your device until you choose. index.html puts the choice back before anything is drawn. */
export function ThemeButton() {
	const [dark, setDark] = useState(isDark);
	useEffect(() => {
		const query = device();
		const on = () => setDark(isDark());
		query.addEventListener("change", on);
		return () => query.removeEventListener("change", on);
	}, []);
	const label = dark ? WORDS.lightMode : WORDS.darkMode;
	const turn = () => {
		const next = dark ? "light" : "dark";
		document.documentElement.dataset.theme = next;
		localStorage.setItem("theme", next);
		setDark(!dark);
	};
	return (
		<button
			type="button"
			title={label}
			aria-label={label}
			onClick={() => {
				if (
					!document.startViewTransition ||
					matchMedia("(prefers-reduced-motion: reduce)").matches
				) {
					turn();
				} else {
					document.startViewTransition(() => flushSync(turn));
				}
			}}
		>
			<Icon name={dark ? "sun" : "moon"} />
		</button>
	);
}
