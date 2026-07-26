-- Type4u memory schema
-- All user input is persisted locally. This file is loaded on first run.

PRAGMA journal_mode = WAL;
PRAGMA foreign_keys = ON;

-- Word/phrase entries the engine knows about
CREATE TABLE IF NOT EXISTS entries (
    id           INTEGER PRIMARY KEY,
    content      TEXT NOT NULL UNIQUE,
    language     TEXT NOT NULL DEFAULT 'mixed',
    frequency    INTEGER NOT NULL DEFAULT 1,
    last_seen    INTEGER NOT NULL,
    source       TEXT NOT NULL DEFAULT 'learned'
);

CREATE INDEX IF NOT EXISTS idx_entries_prefix ON entries(content);
CREATE INDEX IF NOT EXISTS idx_entries_freq ON entries(frequency DESC);

-- Full input history for replay / analysis
CREATE TABLE IF NOT EXISTS input_history (
    id           INTEGER PRIMARY KEY,
    session_id   TEXT NOT NULL,
    context      TEXT,
    typed        TEXT,
    chosen       TEXT,
    source       TEXT,
    timestamp    INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_history_time ON input_history(timestamp DESC);

-- Simple key/value store for app settings (e.g. the LLM config)
CREATE TABLE IF NOT EXISTS config (
    key          TEXT PRIMARY KEY,
    value        TEXT NOT NULL
);

-- Per-candidate feedback (used for re-ranking)
CREATE TABLE IF NOT EXISTS candidate_feedback (
    id           INTEGER PRIMARY KEY,
    input_prefix TEXT NOT NULL,
    candidate    TEXT NOT NULL,
    accepted     INTEGER NOT NULL,
    timestamp    INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_feedback_prefix ON candidate_feedback(input_prefix);
