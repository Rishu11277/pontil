CREATE TABLE users(
  id INTEGER PRIMARY KEY,
  username TEXT NOT NULL UNIQUE,
  salt TEXT NOT NULL,
  iterations INTEGER NOT NULL,
  auth_hash TEXT NOT NULL,
  wrapped_key TEXT NOT NULL,
  recovery_hash TEXT NOT NULL,
  recovery_wrapped_key TEXT NOT NULL,
  seq INTEGER NOT NULL DEFAULT 0,
  records INTEGER NOT NULL DEFAULT 0,
  created INTEGER NOT NULL
);

CREATE TABLE sessions(
  token_hash TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  expires INTEGER NOT NULL
) WITHOUT ROWID;
CREATE INDEX sessions_user ON sessions(user_id);

-- `data` is ciphertext and `id` is a keyed hash. The server cannot tell a bookmark from a visit or a deletion.
CREATE TABLE records(
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id TEXT NOT NULL,
  seq INTEGER NOT NULL,
  data TEXT NOT NULL,
  PRIMARY KEY(user_id, id)
) WITHOUT ROWID;
CREATE UNIQUE INDEX records_seq ON records(user_id, seq);

CREATE TRIGGER records_counted AFTER INSERT ON records BEGIN
  UPDATE users SET records = records + 1 WHERE id = new.user_id;
END;

CREATE TABLE attempts(key TEXT PRIMARY KEY, count INTEGER NOT NULL, resets INTEGER NOT NULL) WITHOUT ROWID;
CREATE TABLE config(key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
