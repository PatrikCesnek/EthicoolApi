-- One phone that proved to run the real app. Not linked to anything it suggested.
CREATE TABLE IF NOT EXISTS devices (
  key_id TEXT PRIMARY KEY,
  public_key TEXT NOT NULL,
  counter INTEGER NOT NULL
) WITHOUT ROWID;

-- One good value of one place. `place` is an OpenStreetMap number, or `typed/<lat>_<lon>` for a place missing there.
CREATE TABLE IF NOT EXISTS suggestions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  place TEXT NOT NULL,
  name TEXT,
  lat REAL,
  lon REAL,
  value TEXT NOT NULL,
  link TEXT,
  date TEXT NOT NULL,
  confirmations INTEGER NOT NULL DEFAULT 0,
  UNIQUE (place, value)
);

-- `voter` is a one-way code of phone, suggestion and a server secret: a vote counts once,
-- but nobody can list what one phone suggested.
CREATE TABLE IF NOT EXISTS votes (
  suggestion_id INTEGER NOT NULL,
  voter TEXT NOT NULL,
  PRIMARY KEY (suggestion_id, voter)
) WITHOUT ROWID;

-- How often a phone did something today. Deleted after two days.
CREATE TABLE IF NOT EXISTS limits (
  day TEXT NOT NULL,
  voter TEXT NOT NULL,
  count INTEGER NOT NULL,
  PRIMARY KEY (day, voter)
) WITHOUT ROWID;
