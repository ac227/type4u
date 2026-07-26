//! Shared candidate-generation pipeline.
//!
//! Used by both the Tauri IPC commands (Svelte settings UI) and the local
//! HTTP server (Swift IMK layer) so the two surfaces can never drift apart.

use std::collections::HashSet;
use std::sync::Arc;

use serde::{Deserialize, Serialize};

use crate::engine::{Candidate, CandidateSource, CompletionEngine, LlmReranker};
use crate::memory::{Entry, MemoryService};
use crate::pinyin;
use crate::pinyin_engine::PinyinEngine;

pub const MAX_CANDIDATES: usize = 8;

/// Process-wide pinyin engine (index construction is not free — build once).
static PINYIN_ENGINE: std::sync::OnceLock<PinyinEngine> = std::sync::OnceLock::new();

pub fn pinyin_engine() -> &'static PinyinEngine {
    PINYIN_ENGINE.get_or_init(PinyinEngine::new)
}

/// Dedicated runtime for LLM calls so sync callers (Tauri sync commands,
/// tiny_http worker thread) can block on the async reranker.
static LLM_RUNTIME: std::sync::OnceLock<tokio::runtime::Runtime> = std::sync::OnceLock::new();

fn llm_runtime() -> &'static tokio::runtime::Runtime {
    LLM_RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("failed to build LLM runtime")
    })
}

#[derive(Debug, Serialize, Deserialize)]
pub struct CandidateResponse {
    pub candidates: Vec<Candidate>,
    pub query: String,
    pub elapsed_us: u128,
}

fn candidate_source_for(entry: &Entry) -> CandidateSource {
    match entry.source.as_str() {
        "manual" | "imported" => CandidateSource::Manual,
        _ => CandidateSource::Learned,
    }
}

/// Generate candidates for `prefix`. The caller must hold the locks on
/// `memory` and `engine` for the duration of this call only — LLM re-ranking
/// happens separately (see [`apply_llm_rerank`]) so no lock spans a network
/// round-trip.
pub fn generate(
    memory: &MemoryService,
    engine: &CompletionEngine,
    prefix: &str,
) -> CandidateResponse {
    let start = std::time::Instant::now();
    let query = engine.extract_query(prefix);
    let mut candidates: Vec<Candidate> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();

    if query.is_empty() {
        return CandidateResponse {
            candidates,
            query: String::new(),
            elapsed_us: start.elapsed().as_micros(),
        };
    }

    // 1) Rule-based Trie matches.
    // README score band: 0.50–0.80.
    let trie_hits = engine.trie.prefix_matches(query, MAX_CANDIDATES);
    for hit in trie_hits {
        if seen.insert(hit.clone()) {
            let freq = memory
                .find_entry(&hit)
                .ok()
                .flatten()
                .map(|e| e.frequency)
                .unwrap_or(1);
            candidates.push(Candidate {
                text: hit,
                source: CandidateSource::Rule,
                score: (0.5 + (freq as f32).ln_1p() * 0.05).min(0.80),
                frequency: freq,
                consumed: None,
            });
        }
    }

    // 2) Long-term memory prefix matches.
    // README score band: 0.70–0.80. A word already found via the trie gets
    // *upgraded* here — the memory match is the stronger signal and must not
    // be shadowed by the trie's lower score band.
    let learned = memory.prefix_entries(query, MAX_CANDIDATES).unwrap_or_default();
    for entry in learned {
        let score = (0.7 + (entry.frequency as f32).ln_1p() * 0.1).min(0.80);
        let source = candidate_source_for(&entry);
        if seen.insert(entry.content.clone()) {
            candidates.push(Candidate {
                text: entry.content.clone(),
                source,
                score,
                frequency: entry.frequency,
                consumed: None,
            });
        } else if let Some(existing) = candidates.iter_mut().find(|c| c.text == entry.content) {
            if score > existing.score {
                existing.score = score;
                existing.source = source;
                existing.frequency = entry.frequency;
            }
        }
    }

    // 3) Fuzzy fallback when we have very few results.
    //    The distance budget scales with query length — a fixed 2 would make
    //    EVERY two-character word match any two-character query.
    let max_dist = match query.chars().count() {
        0..=2 => 0,
        3..=5 => 1,
        _ => 2,
    };
    if candidates.len() < 3 && max_dist > 0 {
        let fuzzy = engine
            .frequency
            .fuzzy_matches(query, max_dist, MAX_CANDIDATES - candidates.len());
        for (text, dist) in fuzzy {
            if seen.insert(text.clone()) {
                let freq = memory
                    .find_entry(&text)
                    .ok()
                    .flatten()
                    .map(|e| e.frequency)
                    .unwrap_or(1);
                let penalty = 1.0 / (1.0 + dist as f32);
                candidates.push(Candidate {
                    text,
                    source: CandidateSource::Rule,
                    score: 0.3 * penalty,
                    frequency: freq,
                    consumed: None,
                });
            }
        }
    }

    // 4) Pinyin results (combined phrase first, then single chars).
    if pinyin_engine().is_pinyin(query) {
        let pinyin_results = pinyin_engine().query_limited(query, MAX_CANDIDATES);
        for (text, consumed) in pinyin_results {
            if seen.insert(text.clone()) {
                let chars_count = text.chars().count();
                candidates.push(Candidate {
                    text,
                    source: CandidateSource::Pinyin,
                    score: if chars_count > 1 { 0.85 } else { 0.75 },
                    frequency: 1,
                    consumed: Some(consumed),
                });
            }
        }
    }

    // 5) Pinyin-aware memory search: score stored entries against pinyin.
    //    These rank above auto-combined phrases because they are real words —
    //    a word already emitted by the pinyin engine (e.g. the auto-combined
    //    你好) gets its score *upgraded* here rather than being skipped.
    let looks_like_pinyin = !query.is_empty() && query.chars().all(|c| c.is_ascii_lowercase());
    if looks_like_pinyin {
        let top_entries = memory.top_entries(1000).unwrap_or_default();
        let mut pinyin_matches: Vec<(String, f32, i64)> = Vec::new();
        for entry in &top_entries {
            if let Some(score_val) = pinyin::score(query, &entry.content) {
                pinyin_matches.push((entry.content.clone(), score_val, entry.frequency));
            }
        }
        pinyin_matches.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
        let mut budget = MAX_CANDIDATES.saturating_sub(candidates.len());
        for (text, score_val, freq) in pinyin_matches {
            let new_score = 0.85 + score_val * 0.15;
            if seen.contains(&text) {
                if let Some(existing) = candidates.iter_mut().find(|c| c.text == text) {
                    if new_score > existing.score {
                        existing.score = new_score;
                        existing.frequency = existing.frequency.max(freq);
                        // Keep source/consumed: the pinyin engine's consumed
                        // prefix is what preserves leftover input.
                    }
                }
            } else if budget > 0 {
                seen.insert(text.clone());
                candidates.push(Candidate {
                    text,
                    source: CandidateSource::Pinyin,
                    score: new_score,
                    frequency: freq,
                    consumed: None,
                });
                budget -= 1;
            }
        }
    }

    // 6) Candidate feedback: what the user has previously accepted (or
    //    ignored) for this exact query nudges the ranking. Neutral prior is
    //    0.5, so untouched candidates are unaffected.
    for cand in candidates.iter_mut() {
        if let Ok(acceptance) = memory.feedback_acceptance(query, &cand.text) {
            cand.score += (acceptance - 0.5) * 0.2;
        }
    }

    // Sort and truncate.
    candidates.sort_by(|a, b| {
        b.score
            .partial_cmp(&a.score)
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    candidates.truncate(MAX_CANDIDATES);

    CandidateResponse {
        candidates,
        query: query.to_string(),
        elapsed_us: start.elapsed().as_micros(),
    }
}

/// Re-rank `response.candidates` with the configured LLM, blocking for at
/// most `timeout_ms` (+ a small margin). Matched candidates are boosted by
/// their LLM position; brand-new suggestions are appended with the `Llm`
/// source. On any error or timeout the response is left untouched.
///
/// Must be called with all engine/memory locks released.
pub fn apply_llm_rerank(
    response: &mut CandidateResponse,
    reranker: Arc<dyn LlmReranker>,
    context: Option<&str>,
    timeout_ms: u64,
) {
    if response.query.is_empty() {
        return;
    }
    let texts: Vec<String> = response.candidates.iter().map(|c| c.text.clone()).collect();
    let query = response.query.clone();

    let result = llm_runtime().block_on(async {
        tokio::time::timeout(
            std::time::Duration::from_millis(timeout_ms.max(100) + 250),
            reranker.rerank(&query, context, &texts),
        )
        .await
    });

    let order = match result {
        Ok(Ok(order)) if !order.is_empty() => order,
        _ => return,
    };

    for (i, text) in order.iter().enumerate() {
        let boost = 0.95 - i as f32 * 0.03;
        if let Some(existing) = response.candidates.iter_mut().find(|c| &c.text == text) {
            existing.score = existing.score.max(boost);
        } else if !text.trim().is_empty() {
            response.candidates.push(Candidate {
                text: text.clone(),
                source: CandidateSource::Llm,
                score: boost,
                frequency: 1,
                consumed: None,
            });
        }
    }

    response.candidates.sort_by(|a, b| {
        b.score
            .partial_cmp(&a.score)
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    response.candidates.truncate(MAX_CANDIDATES);
}

/// Run a one-shot connectivity probe against an LLM config. Returns the
/// model's raw suggestions on success so the UI can show something concrete.
pub fn probe_llm(config: crate::engine::LlmConfig) -> Result<Vec<String>, String> {
    if config.api_key.is_empty() {
        return Err("API key 为空".to_string());
    }
    // Give the probe a generous floor so a slow first connection doesn't
    // masquerade as a broken config.
    let mut probe_config = config;
    probe_config.timeout_ms = probe_config.timeout_ms.max(5_000);
    let timeout_ms = probe_config.timeout_ms;
    let reranker = crate::engine::OpenAiReranker::new(probe_config);

    let result = llm_runtime().block_on(async {
        tokio::time::timeout(
            std::time::Duration::from_millis(timeout_ms + 500),
            reranker.rerank("ni", Some("你好，"), &["你好".into(), "你们".into()]),
        )
        .await
    });

    match result {
        Ok(Ok(suggestions)) => Ok(suggestions),
        Ok(Err(e)) => Err(e.to_string()),
        Err(_) => Err(format!("请求超时（>{timeout_ms}ms）")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn setup() -> (MemoryService, CompletionEngine) {
        let mut memory = MemoryService::open(std::path::Path::new(":memory:")).unwrap();
        let words: Vec<String> = ["你好", "你好世界", "今天", "hello", "hello world", "help"]
            .into_iter()
            .map(String::from)
            .collect();
        memory.bulk_upsert(&words, "mixed", "imported").unwrap();
        let mut engine = CompletionEngine::new();
        for w in &words {
            engine.insert(w, 1, "mixed".into());
        }
        (memory, engine)
    }

    #[test]
    fn pinyin_query_finds_real_words_from_memory() {
        let (memory, engine) = setup();
        let resp = generate(&memory, &engine, "nihao");
        assert_eq!(resp.query, "nihao");
        let texts: Vec<&str> = resp.candidates.iter().map(|c| c.text.as_str()).collect();
        assert!(texts.contains(&"你好"), "expected 你好 in {texts:?}");
        // The memory match must outrank the auto-combined phrase.
        assert_eq!(resp.candidates[0].text, "你好");
    }

    #[test]
    fn english_word_produces_no_pinyin_garbage() {
        let (memory, engine) = setup();
        // "hello" is NOT segmentable pinyin ("he" + dead-end "llo") — the old
        // skip-on-error segmentation produced 何哦 here.
        let resp = generate(&memory, &engine, "hello");
        let texts: Vec<&str> = resp.candidates.iter().map(|c| c.text.as_str()).collect();
        assert!(texts.contains(&"hello"));
        assert!(
            resp.candidates
                .iter()
                .all(|c| !c.text.chars().any(|ch| ('\u{4E00}'..='\u{9FFF}').contains(&ch))),
            "unexpected Chinese candidates for 'hello': {texts:?}"
        );
    }

    #[test]
    fn learned_word_not_shadowed_by_trie() {
        let (mut memory, mut engine) = setup();
        // Simulate heavy use of 你好世界.
        for _ in 0..10 {
            memory.upsert_entry("你好世界", "zh", "learned").unwrap();
        }
        engine.insert("你好世界", 10, "zh".into());
        let resp = generate(&memory, &engine, "你好");
        let cand = resp
            .candidates
            .iter()
            .find(|c| c.text == "你好世界")
            .expect("你好世界 should be a candidate");
        // Score must come from the learned band (≥0.7), not the trie band.
        assert!(cand.score >= 0.7, "score {} still in trie band", cand.score);
    }

    #[test]
    fn feedback_nudges_ranking() {
        let (mut memory, engine) = setup();
        let before = generate(&memory, &engine, "hel");
        assert!(!before.candidates.is_empty());
        // The user repeatedly accepts "help" for query "hel".
        for _ in 0..5 {
            memory.record_feedback("hel", "help", true).unwrap();
        }
        let after = generate(&memory, &engine, "hel");
        let help_before = before.candidates.iter().position(|c| c.text == "help");
        let help_after = after.candidates.iter().position(|c| c.text == "help");
        assert!(
            help_after <= help_before,
            "feedback should not demote: before {help_before:?} after {help_after:?}"
        );
        let score_before = before.candidates.iter().find(|c| c.text == "help").unwrap().score;
        let score_after = after.candidates.iter().find(|c| c.text == "help").unwrap().score;
        assert!(score_after > score_before);
    }

    #[test]
    fn empty_prefix_yields_empty_response() {
        let (memory, engine) = setup();
        let resp = generate(&memory, &engine, "");
        assert!(resp.candidates.is_empty());
        assert_eq!(resp.query, "");
    }

    #[test]
    fn scores_respect_readme_bands() {
        let (mut memory, mut engine) = setup();
        for _ in 0..50 {
            memory.upsert_entry("hello", "en", "learned").unwrap();
        }
        engine.insert("hello", 50, "en".into());
        let resp = generate(&memory, &engine, "hel");
        for c in &resp.candidates {
            match c.source {
                CandidateSource::Rule | CandidateSource::Learned | CandidateSource::Manual => {
                    assert!(
                        c.score <= 0.80 + 0.11,
                        "{} score {} above band (+feedback margin)",
                        c.text,
                        c.score
                    );
                }
                _ => {}
            }
        }
    }
}
