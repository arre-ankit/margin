import {
	browserSupportsWebAuthn,
	startAuthentication,
	startRegistration,
} from "@simplewebauthn/browser";
import type {
	PublicKeyCredentialCreationOptionsJSON,
	PublicKeyCredentialRequestOptionsJSON,
} from "@simplewebauthn/browser";
import { useEffect, useRef, useState } from "react";
import { api, changed, useApi } from "./api.ts";
import { DeleteButton } from "./snippets.tsx";
import { WORDS } from "./words.ts";

type Passkey = { id: string; name: string; created_at: number; used_at: number | null };

const touch = navigator.maxTouchPoints > 1;
const device = /iPhone/.test(navigator.userAgent)
	? "iPhone"
	: /iPad/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && touch)
		? "iPad"
		: /Macintosh/.test(navigator.userAgent)
			? "Mac"
			: "Device";
/** What this device calls it. */
export const METHOD = device === "Mac" ? "Touch ID" : device === "Device" ? "a passkey" : "Face ID";
export const passkeysWork = browserSupportsWebAuthn();

function explain(error: unknown): string {
	const { name, message } = error as Error;
	if (name === "NotAllowedError" || name === "AbortError") {
		return `${METHOD === "a passkey" ? "The passkey" : METHOD} was cancelled. Try again.`;
	}
	return name === "InvalidStateError" ? "This device is already set up." : message;
}

export async function openWithPasskey(): Promise<void> {
	const optionsJSON = await api<PublicKeyCredentialRequestOptionsJSON>(
		"/passkeys/open/options",
		"POST",
	);
	const response = await startAuthentication({ optionsJSON }).catch((error: unknown) => {
		throw new Error(explain(error));
	});
	await api("/passkeys/open", "POST", response);
}

export function SecurityDialog({ onClose }: { onClose: () => void }) {
	const ref = useRef<HTMLDialogElement>(null);
	const { data, error: loadError } = useApi<Passkey[]>("/passkeys");
	const [busy, setBusy] = useState(false);
	const [error, setError] = useState("");
	useEffect(() => ref.current!.showModal(), []);
	const add = async () => {
		setBusy(true);
		setError("");
		try {
			const optionsJSON = await api<PublicKeyCredentialCreationOptionsJSON>(
				"/passkeys/options",
				"POST",
			);
			const response = await startRegistration({ optionsJSON });
			await api("/passkeys", "POST", { response, name: device });
			changed();
		} catch (error_) {
			setError(explain(error_));
		} finally {
			setBusy(false);
		}
	};
	const day = (t: number) => new Date(t).toLocaleDateString(undefined, { dateStyle: "medium" });
	return (
		<dialog ref={ref} onClose={onClose} aria-label={WORDS.security}>
			<div className="row">
				<h2 className="grow">{WORDS.security}</h2>
				<button type="button" onClick={() => ref.current!.close()}>
					Close
				</button>
			</div>
			<p>
				Open Margin with {METHOD} instead of typing your passcode. The passcode still works as a
				backup.
			</p>
			{passkeysWork ? (
				<button type="button" className="primary" disabled={busy} onClick={() => void add()}>
					{busy ? "Waiting for your device…" : `Set up ${METHOD}`}
				</button>
			) : (
				<p className="muted">This browser doesn’t support passkeys.</p>
			)}
			{(error || loadError) && (
				<p className="error" role="alert">
					{error || loadError}
				</p>
			)}
			<ul className="links">
				{(data ?? []).map((p) => (
					<li key={p.id}>
						<span className="link-text grow link-row">
							<span>{p.name}</span>
							<small>
								{p.used_at ? `Last used ${day(p.used_at)}` : `Added ${day(p.created_at)}`}
							</small>
						</span>
						<DeleteButton
							label="Remove"
							sureLabel="Remove for good"
							onDelete={() =>
								api(`/passkeys/${p.id}`, "DELETE").then(changed, (error_: Error) =>
									setError(error_.message),
								)
							}
						/>
					</li>
				))}
			</ul>
			<p className="muted">
				The Mac and iPhone apps remember your passcode, so they sign themselves back in. If you lose
				a device, change the passcode: that signs out every device and removes every Face ID.
			</p>
			<div className="row">
				<span className="grow" />
				<button
					type="button"
					onClick={() =>
						void api("/logout", "POST").then(
							() => window.location.reload(),
							(error_: Error) => setError(error_.message),
						)
					}
				>
					{WORDS.signOut}
				</button>
				<DeleteButton
					label={WORDS.signOutEverywhere}
					sureLabel={WORDS.signOutEverywhereSure}
					onDelete={() =>
						api("/logout/everywhere", "POST").then(
							() => window.location.reload(),
							(error_: Error) => setError(error_.message),
						)
					}
				/>
			</div>
		</dialog>
	);
}
