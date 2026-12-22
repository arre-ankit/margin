import { useSyncExternalStore } from "react";
import type { AnchorHTMLAttributes } from "react";

const subscribe = (fn: () => void) => {
	window.addEventListener("popstate", fn);
	return () => window.removeEventListener("popstate", fn);
};
export const useUrl = () =>
	new URL(
		useSyncExternalStore(subscribe, () => window.location.href),
		window.location.origin,
	);

/** Finds open over their wall, so the wall behind them stays where it was. */
export function go(to: string, replace = false, stay = replace): void {
	if (replace) {
		history.replaceState(null, "", to);
	} else {
		history.pushState(null, "", to);
	}
	window.dispatchEvent(new PopStateEvent("popstate"));
	if (!stay) {
		window.scrollTo(0, 0);
	}
}

export function A({
	href,
	onClick,
	...rest
}: AnchorHTMLAttributes<HTMLAnchorElement> & { href: string }) {
	return (
		<a
			href={href}
			onClick={(e) => {
				onClick?.(e);
				if (e.defaultPrevented || e.metaKey || e.ctrlKey || e.shiftKey || e.button) {
					return;
				}
				e.preventDefault();
				go(href);
			}}
			{...rest}
		/>
	);
}
