const PATHS = {
	trash: "M4 6.5h16M9.5 6V4.2h5V6M6 6.5l.9 13.3h10.2L18 6.5M10 10.5v5.5M14 10.5v5.5",
	plus: "M12 5v14M5 12h14",
	sun: "M12 8a4 4 0 1 0 0 8 4 4 0 0 0 0-8zM12 2.8v2M12 19.2v2M2.8 12h2M19.2 12h2M5.5 5.5l1.4 1.4M17.1 17.1l1.4 1.4M18.5 5.5l-1.4 1.4M6.9 17.1l-1.4 1.4",
	moon: "M19.8 14.2A8.2 8.2 0 0 1 9.8 4.2a8.2 8.2 0 1 0 10 10z",
	info: "M12 3.4a8.6 8.6 0 1 0 0 17.2 8.6 8.6 0 0 0 0-17.2zM12 11v5.2M12 7.7v.1",
	lock: "M6 11h12v9H6zM8.5 11V8a3.5 3.5 0 0 1 7 0v3",
};

export function Icon({ name }: { name: keyof typeof PATHS }) {
	return (
		<svg className="icon" viewBox="0 0 24 24" aria-hidden="true">
			<path d={PATHS[name]} />
		</svg>
	);
}

/** A clock running backwards. Its hands are the pen's nib from the history page, and they wind back as you point at it. */
export function HistoryIcon() {
	return (
		<svg className="icon icon-history" viewBox="0 0 24 24" aria-hidden="true">
			<g className="ring">
				<path d="M4.2 9.2A8.6 8.6 0 1 1 3.6 14M3.4 4.6l.6 4.9 4.9-.7" />
			</g>
			<path d="M12 12l3.4 2.2" />
			<path
				d="M12 5.6c1.5 2.1 1.9 3.6 1.9 4.7a1.9 1.9 0 0 1-3.8 0c0-1.1.4-2.6 1.9-4.7z"
				className="hand"
			/>
		</svg>
	);
}
