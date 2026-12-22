-- Every sign-in is a row, so signing out really ends it. Only a fingerprint of the cookie is kept.
-- `lock` is a fingerprint of the passcode in use at the time: change the passcode and none of these count.
CREATE TABLE sessions (
	id TEXT PRIMARY KEY,
	lock TEXT NOT NULL,
	passkey TEXT,
	created_at INTEGER NOT NULL,
	expires_at INTEGER NOT NULL
);
ALTER TABLE passkeys ADD COLUMN lock TEXT;

-- Wrong passcodes in the last day. The same wrong guess from one network counts once.
CREATE TABLE login_attempts (
	network TEXT NOT NULL,
	guess TEXT NOT NULL,
	at INTEGER NOT NULL,
	PRIMARY KEY (network, guess)
);
CREATE INDEX login_attempts_at ON login_attempts (at);

-- How much of each daily limit is used.
CREATE TABLE usage (
	day TEXT NOT NULL,
	what TEXT NOT NULL,
	n INTEGER NOT NULL,
	PRIMARY KEY (day, what)
);

INSERT INTO signing_keys (name, value) VALUES ('fingerprint', lower(hex(randomblob(32))));
