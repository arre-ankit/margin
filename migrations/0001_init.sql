-- Everything you keep is an entry: a book, a chapter, a video, a problem, a note, or a snippet inside one.
CREATE TABLE topics (
	name TEXT PRIMARY KEY,
	position INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE entries (
	id TEXT PRIMARY KEY,
	kind TEXT NOT NULL,
	parent_id TEXT REFERENCES entries(id) ON DELETE CASCADE,
	topic TEXT,
	title TEXT NOT NULL DEFAULT '',
	body TEXT NOT NULL DEFAULT '',
	extra TEXT NOT NULL DEFAULT '', -- the quoted passage, or what the AI read in handwriting and images
	meta TEXT NOT NULL DEFAULT '{}',
	position INTEGER NOT NULL DEFAULT 0,
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);
CREATE INDEX entries_parent ON entries(parent_id, position, created_at);
CREATE INDEX entries_kind ON entries(kind, created_at);
CREATE INDEX entries_topic ON entries(topic, kind);

CREATE TABLE files (
	id TEXT PRIMARY KEY,
	entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
	role TEXT NOT NULL,
	name TEXT NOT NULL,
	mime TEXT NOT NULL,
	size INTEGER NOT NULL,
	UNIQUE (entry_id, role)
);

-- Links have no direction, so each pair is stored once with a < b.
CREATE TABLE links (
	a TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
	b TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
	created_at INTEGER NOT NULL,
	PRIMARY KEY (a, b),
	CHECK (a < b)
);
CREATE INDEX links_b ON links(b);

CREATE TABLE login_failures (ip TEXT NOT NULL, at INTEGER NOT NULL);
CREATE INDEX login_failures_ip ON login_failures(ip, at);

CREATE VIRTUAL TABLE entries_fts USING fts5(title, body, extra, content='entries', content_rowid='rowid', tokenize='porter unicode61');
CREATE TRIGGER entries_ai AFTER INSERT ON entries BEGIN
	INSERT INTO entries_fts(rowid, title, body, extra) VALUES (new.rowid, new.title, new.body, new.extra);
END;
CREATE TRIGGER entries_ad AFTER DELETE ON entries BEGIN
	INSERT INTO entries_fts(entries_fts, rowid, title, body, extra) VALUES ('delete', old.rowid, old.title, old.body, old.extra);
END;
CREATE TRIGGER entries_au AFTER UPDATE OF title, body, extra ON entries BEGIN
	INSERT INTO entries_fts(entries_fts, rowid, title, body, extra) VALUES ('delete', old.rowid, old.title, old.body, old.extra);
	INSERT INTO entries_fts(rowid, title, body, extra) VALUES (new.rowid, new.title, new.body, new.extra);
END;

INSERT INTO topics (name, position) VALUES
	('System design', 0), ('DSA', 1), ('LLD', 2), ('Databases', 3), ('Computer networks', 4), ('Machine learning', 5), ('Evals', 6);
