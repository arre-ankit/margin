-- Face ID and Touch ID. Only public keys are kept here; faces and fingerprints never leave the device.
CREATE TABLE passkeys (
	id TEXT PRIMARY KEY,
	public_key BLOB NOT NULL,
	counter INTEGER NOT NULL,
	transports TEXT NOT NULL DEFAULT '[]',
	name TEXT NOT NULL,
	created_at INTEGER NOT NULL,
	used_at INTEGER
);

-- A challenge may be answered once. Rows can go once the challenge has expired.
CREATE TABLE used_challenges (challenge TEXT PRIMARY KEY, expires_at INTEGER NOT NULL);

-- Signs challenges. Kept apart from the passcode, so strangers never receive anything derived from it.
CREATE TABLE signing_keys (name TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO signing_keys (name, value) VALUES ('challenge', lower(hex(randomblob(32))));
