-- Deleting moves things to the trash. They're removed for real 30 days later.
-- Everything deleted together shares one time, so it can be restored together.
ALTER TABLE entries ADD COLUMN deleted_at INTEGER;
CREATE INDEX entries_deleted ON entries(deleted_at) WHERE deleted_at IS NOT NULL;

-- What the app normally reads.
CREATE VIEW live AS SELECT * FROM entries WHERE deleted_at IS NULL;
