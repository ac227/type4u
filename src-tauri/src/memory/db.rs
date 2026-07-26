//! Long-term memory service backed by a local SQLite database.

use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};

const SCHEMA_SQL: &str = include_str!("schema.sql");

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Entry {
    pub id: i64,
    pub content: String,
    pub language: String,
    pub frequency: i64,
    pub last_seen: i64,
    pub source: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HistoryRow {
    pub id: i64,
    pub session_id: String,
    pub context: Option<String>,
    pub typed: Option<String>,
    pub chosen: Option<String>,
    pub source: Option<String>,
    pub timestamp: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MemoryStats {
    pub total_entries: i64,
    pub total_inputs: i64,
    pub today_inputs: i64,
    pub top_words: Vec<Entry>,
    pub recently_added: Vec<Entry>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct ImportResult {
    pub inserted: usize,
    pub skipped: usize,
}

pub struct MemoryService {
    conn: Connection,
}

impl MemoryService {
    pub fn open(path: &Path) -> Result<Self> {
        let conn = Connection::open(path).with_context(|| format!("open db {path:?}"))?;
        conn.execute_batch(SCHEMA_SQL).context("apply schema")?;
        Ok(Self { conn })
    }

    fn now() -> i64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs() as i64)
            .unwrap_or(0)
    }

    pub fn upsert_entry(&mut self, content: &str, language: &str, source: &str) -> Result<()> {
        let now = Self::now();
        self.conn.execute(
            "INSERT INTO entries (content, language, frequency, last_seen, source)
             VALUES (?1, ?2, 1, ?3, ?4)
             ON CONFLICT(content) DO UPDATE SET
                frequency = frequency + 1,
                last_seen = ?3",
            params![content, language, now, source],
        )?;
        Ok(())
    }

    pub fn boost(&mut self, content: &str, delta: i64) -> Result<()> {
        let now = Self::now();
        self.conn.execute(
            "UPDATE entries SET frequency = frequency + ?1, last_seen = ?2 WHERE content = ?3",
            params![delta, now, content],
        )?;
        Ok(())
    }

    pub fn record_input(
        &mut self,
        session_id: &str,
        context: Option<&str>,
        typed: Option<&str>,
        chosen: Option<&str>,
        source: Option<&str>,
    ) -> Result<()> {
        self.conn.execute(
            "INSERT INTO input_history (session_id, context, typed, chosen, source, timestamp)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            params![session_id, context, typed, chosen, source, Self::now()],
        )?;
        Ok(())
    }

    pub fn record_feedback(&mut self, prefix: &str, candidate: &str, accepted: bool) -> Result<()> {
        self.conn.execute(
            "INSERT INTO candidate_feedback (input_prefix, candidate, accepted, timestamp)
             VALUES (?1, ?2, ?3, ?4)",
            params![prefix, candidate, accepted as i32, Self::now()],
        )?;
        Ok(())
    }

    pub fn all_entries(&self) -> Result<Vec<Entry>> {
        let mut stmt = self.conn.prepare(
            "SELECT id, content, language, frequency, last_seen, source FROM entries",
        )?;
        let rows = stmt.query_map([], |row| {
            Ok(Entry {
                id: row.get(0)?,
                content: row.get(1)?,
                language: row.get(2)?,
                frequency: row.get(3)?,
                last_seen: row.get(4)?,
                source: row.get(5)?,
            })
        })?;
        Ok(rows.filter_map(Result::ok).collect())
    }

    pub fn top_entries(&self, limit: usize) -> Result<Vec<Entry>> {
        let mut stmt = self.conn.prepare(
            "SELECT id, content, language, frequency, last_seen, source
             FROM entries ORDER BY frequency DESC LIMIT ?1",
        )?;
        let rows = stmt.query_map(params![limit as i64], |row| {
            Ok(Entry {
                id: row.get(0)?,
                content: row.get(1)?,
                language: row.get(2)?,
                frequency: row.get(3)?,
                last_seen: row.get(4)?,
                source: row.get(5)?,
            })
        })?;
        Ok(rows.filter_map(Result::ok).collect())
    }

    pub fn recent_entries(&self, limit: usize) -> Result<Vec<Entry>> {
        let mut stmt = self.conn.prepare(
            "SELECT id, content, language, frequency, last_seen, source
             FROM entries ORDER BY last_seen DESC LIMIT ?1",
        )?;
        let rows = stmt.query_map(params![limit as i64], |row| {
            Ok(Entry {
                id: row.get(0)?,
                content: row.get(1)?,
                language: row.get(2)?,
                frequency: row.get(3)?,
                last_seen: row.get(4)?,
                source: row.get(5)?,
            })
        })?;
        Ok(rows.filter_map(Result::ok).collect())
    }

    pub fn prefix_entries(&self, prefix: &str, limit: usize) -> Result<Vec<Entry>> {
        if prefix.is_empty() {
            return Ok(Vec::new());
        }
        // Escape LIKE wildcards so a typed '%' or '_' can't act as one.
        let escaped = prefix
            .replace('\\', "\\\\")
            .replace('%', "\\%")
            .replace('_', "\\_");
        let pattern = format!("{}%", escaped);
        let mut stmt = self.conn.prepare(
            "SELECT id, content, language, frequency, last_seen, source
             FROM entries WHERE content LIKE ?1 ESCAPE '\\' COLLATE NOCASE
             ORDER BY frequency DESC LIMIT ?2",
        )?;
        let rows = stmt.query_map(params![pattern, limit as i64], |row| {
            Ok(Entry {
                id: row.get(0)?,
                content: row.get(1)?,
                language: row.get(2)?,
                frequency: row.get(3)?,
                last_seen: row.get(4)?,
                source: row.get(5)?,
            })
        })?;
        Ok(rows.filter_map(Result::ok).collect())
    }

    pub fn total_inputs(&self) -> Result<i64> {
        Ok(self
            .conn
            .query_row("SELECT COUNT(*) FROM input_history", [], |r| r.get(0))?)
    }

    pub fn today_inputs(&self) -> Result<i64> {
        let now = Self::now();
        // Treat the "day" as the last 24h rolling window to avoid timezone noise in the demo.
        let threshold = now - 24 * 60 * 60;
        Ok(self.conn.query_row(
            "SELECT COUNT(*) FROM input_history WHERE timestamp >= ?1",
            params![threshold],
            |r| r.get(0),
        )?)
    }

    pub fn total_entries(&self) -> Result<i64> {
        Ok(self
            .conn
            .query_row("SELECT COUNT(*) FROM entries", [], |r| r.get(0))?)
    }

    pub fn recent_history(&self, limit: usize) -> Result<Vec<HistoryRow>> {
        let mut stmt = self.conn.prepare(
            "SELECT id, session_id, context, typed, chosen, source, timestamp
             FROM input_history ORDER BY timestamp DESC LIMIT ?1",
        )?;
        let rows = stmt.query_map(params![limit as i64], |row| {
            Ok(HistoryRow {
                id: row.get(0)?,
                session_id: row.get(1)?,
                context: row.get(2)?,
                typed: row.get(3)?,
                chosen: row.get(4)?,
                source: row.get(5)?,
                timestamp: row.get(6)?,
            })
        })?;
        Ok(rows.filter_map(Result::ok).collect())
    }

    pub fn feedback_acceptance(&self, prefix: &str, candidate: &str) -> Result<f32> {
        let (accepted, total): (i64, i64) = self.conn.query_row(
            "SELECT
                COALESCE(SUM(accepted), 0),
                COUNT(*)
             FROM candidate_feedback
             WHERE input_prefix = ?1 AND candidate = ?2",
            params![prefix, candidate],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )?;
        if total == 0 {
            Ok(0.5)
        } else {
            Ok(accepted as f32 / total as f32)
        }
    }

    pub fn find_entry(&self, content: &str) -> Result<Option<Entry>> {
        let result = self
            .conn
            .query_row(
                "SELECT id, content, language, frequency, last_seen, source
                 FROM entries WHERE content = ?1",
                params![content],
                |row| {
                    Ok(Entry {
                        id: row.get(0)?,
                        content: row.get(1)?,
                        language: row.get(2)?,
                        frequency: row.get(3)?,
                        last_seen: row.get(4)?,
                        source: row.get(5)?,
                    })
                },
            )
            .optional()?;
        Ok(result)
    }

    pub fn forget_entry(&mut self, content: &str) -> Result<bool> {
        let affected = self
            .conn
            .execute("DELETE FROM entries WHERE content = ?1", params![content])?;
        Ok(affected > 0)
    }

    pub fn bulk_upsert(&mut self, words: &[String], language: &str, source: &str) -> Result<ImportResult> {
        let mut result = ImportResult::default();
        let tx = self.conn.transaction()?;
        let now = Self::now();
        for word in words {
            let trimmed = word.trim();
            if trimmed.is_empty() {
                continue;
            }
            // If the entry already exists, skip it. Importing must be
            // idempotent — re-running an import (or the demo seed on every
            // launch) must not inflate frequencies.
            let existing: Option<i64> = tx
                .query_row(
                    "SELECT id FROM entries WHERE content = ?1",
                    params![trimmed],
                    |r| r.get(0),
                )
                .optional()?;
            if existing.is_some() {
                result.skipped += 1;
            } else {
                tx.execute(
                    "INSERT INTO entries (content, language, frequency, last_seen, source)
                     VALUES (?1, ?2, 1, ?3, ?4)",
                    params![trimmed, language, now, source],
                )?;
                result.inserted += 1;
            }
        }
        tx.commit()?;
        Ok(result)
    }

    pub fn export_entries(&self) -> Result<Vec<Entry>> {
        self.all_entries()
    }

    pub fn get_config(&self, key: &str) -> Result<Option<String>> {
        let value = self
            .conn
            .query_row(
                "SELECT value FROM config WHERE key = ?1",
                params![key],
                |row| row.get(0),
            )
            .optional()?;
        Ok(value)
    }

    pub fn set_config(&mut self, key: &str, value: &str) -> Result<()> {
        self.conn.execute(
            "INSERT INTO config (key, value) VALUES (?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value = ?2",
            params![key, value],
        )?;
        Ok(())
    }
}
