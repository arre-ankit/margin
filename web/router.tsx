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

export function go(to: string, replace = false): void {
	if (replace) {
		history.replaceState(null, "", to);
	} else {
		history.pushState(null, "", to);
	}
	window.dispatchEvent(new PopStateEvent("popstate"));
	if (!replace) {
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
