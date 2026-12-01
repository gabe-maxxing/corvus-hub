PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;
CREATE TABLE IF NOT EXISTS nodes (
  id TEXT PRIMARY KEY, type TEXT NOT NULL, agent TEXT NOT NULL,
  created_at REAL NOT NULL, tokens_in INTEGER NOT NULL DEFAULT 0,
  tokens_out INTEGER NOT NULL DEFAULT 0, cost REAL, status TEXT NOT NULL,
  crow_payload TEXT, raw_text TEXT NOT NULL DEFAULT '', project TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS edges (
  source TEXT NOT NULL REFERENCES nodes(id), target TEXT NOT NULL REFERENCES nodes(id),
  kind TEXT NOT NULL, PRIMARY KEY(source,target,kind)
);
CREATE TABLE IF NOT EXISTS envelopes (
  sequence INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL UNIQUE,
  parent_id TEXT, sender TEXT NOT NULL, recipient TEXT NOT NULL, ctrl TEXT NOT NULL,
  topic TEXT NOT NULL, body TEXT NOT NULL, created_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS envelope_route ON envelopes(recipient,sequence);
CREATE INDEX IF NOT EXISTS node_time ON nodes(created_at DESC);
CREATE TABLE IF NOT EXISTS experiments (
  id TEXT PRIMARY KEY REFERENCES nodes(id), agent TEXT NOT NULL,
  codec TEXT NOT NULL, noise INTEGER NOT NULL, raw_tokens INTEGER NOT NULL,
  sent_tokens INTEGER NOT NULL, acknowledged INTEGER NOT NULL DEFAULT 0,
  passed INTEGER, created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS deliveries (
  id TEXT PRIMARY KEY REFERENCES envelopes(id), attempt INTEGER NOT NULL, next_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS usage_snapshots (
  provider TEXT PRIMARY KEY, tokens INTEGER NOT NULL, fetched_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS selections (
  integration TEXT NOT NULL, id TEXT NOT NULL, PRIMARY KEY(integration,id)
);
CREATE TABLE IF NOT EXISTS forge_repos (
  id TEXT PRIMARY KEY, upstream TEXT NOT NULL, checkout TEXT NOT NULL, branch TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS forge_reviews (
  repo TEXT NOT NULL, branch TEXT NOT NULL, tree TEXT NOT NULL, issue TEXT NOT NULL,
  PRIMARY KEY(repo,branch)
);
CREATE TABLE IF NOT EXISTS forge_bases (
  repo TEXT NOT NULL, branch TEXT NOT NULL, head TEXT NOT NULL, config TEXT NOT NULL,
  PRIMARY KEY(repo,branch)
);
CREATE TABLE IF NOT EXISTS forge_sync (
  repo TEXT NOT NULL, branch TEXT NOT NULL, head TEXT NOT NULL,
  upstream_head TEXT NOT NULL, tree TEXT NOT NULL, config TEXT NOT NULL,
  PRIMARY KEY(repo,branch)
);
CREATE TABLE IF NOT EXISTS forge_pr_heads (
  url TEXT PRIMARY KEY, sha TEXT NOT NULL
);
