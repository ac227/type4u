//! Tauri command handlers — the public IPC surface for the Svelte frontend.

use std::sync::Arc;

use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use tauri::State;

use crate::engine::{
    Candidate, CandidateSource, CompletionEngine, LlmConfig,
};
use crate::memory::{Entry, HistoryRow, ImportResult, MemoryService, MemoryStats};
use crate::pinyin;
use crate::pinyin_engine::PinyinEngine;
use crate::AppState;

/// Lazy-initialized pinyin engine (built on first use).
static PINYIN_ENGINE: std::sync::OnceLock<PinyinEngine> = std::sync::OnceLock::new();

fn get_pinyin_engine() -> &'static PinyinEngine {
    PINYIN_ENGINE.get_or_init(PinyinEngine::new)
}

const MAX_CANDIDATES: usize = 8;

#[derive(Debug, Serialize, Deserialize)]
pub struct CandidateResponse {
    pub candidates: Vec<Candidate>,
    pub query: String,
    pub elapsed_us: u128,
}

fn extract<'a>(
    state: &'a State<'_, AppState>,
) -> (
    &'a Arc<Mutex<MemoryService>>,
    &'a Arc<Mutex<CompletionEngine>>,
) {
    (&state.memory, &state.engine)
}

#[tauri::command]
pub fn get_candidates(
    app: State<'_, AppState>,
    prefix: String,
    _context: Option<String>,
) -> Result<CandidateResponse, String> {
    let start = std::time::Instant::now();
    let (memory_arc, engine_arc) = extract(&app);
    let query = engine_arc.lock().extract_query(&prefix);
    let mut candidates: Vec<Candidate> = Vec::new();
    let mut seen: std::collections::HashSet<String> = std::collections::HashSet::new();

    if query.is_empty() {
        return Ok(CandidateResponse {
            candidates,
            query: String::new(),
            elapsed_us: start.elapsed().as_micros(),
        });
    }

    // 1) Rule-based Trie matches.
    let trie_hits = engine_arc.lock().trie.prefix_matches(query, MAX_CANDIDATES);
    let memory = memory_arc.lock();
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
                score: 0.5 + (freq as f32).ln_1p() * 0.05,
                frequency: freq,
                consumed: None,
            });
        }
    }

    // 2) Long-term memory prefix matches.
    let learned = memory.prefix_entries(query, MAX_CANDIDATES).unwrap_or_default();
    for entry in learned {
        if seen.insert(entry.content.clone()) {
            candidates.push(Candidate {
                text: entry.content.clone(),
                source: candidate_source_for(&entry),
                score: 0.7 + (entry.frequency as f32).ln_1p() * 0.1,
                frequency: entry.frequency,
                consumed: None,
            });
        }
    }

    // 3) Fuzzy fallback when we have very few results.
    if candidates.len() < 3 {
        let fuzzy = engine_arc
            .lock()
            .frequency
            .fuzzy_matches(query, 2, MAX_CANDIDATES - candidates.len());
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

    // 4) Pinyin results (single chars + combined phrases).
    if get_pinyin_engine().is_pinyin(query) {
        let pinyin_results = get_pinyin_engine().query_limited(query, MAX_CANDIDATES);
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
    //    These rank above auto-combined phrases because they are real words.
    let looks_like_pinyin = query.len() >= 1 && query.chars().all(|c| c.is_ascii_lowercase());
    if candidates.len() < MAX_CANDIDATES && looks_like_pinyin {
        let top_entries = memory.top_entries(200).unwrap_or_default();
        let mut pinyin_matches: Vec<(String, f32, i64)> = Vec::new();
        for entry in &top_entries {
            if seen.contains(&entry.content) {
                continue;
            }
            if let Some(score_val) = pinyin::score(query, &entry.content) {
                pinyin_matches.push((entry.content.clone(), score_val, entry.frequency));
            }
        }
        pinyin_matches.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
        for (text, score_val, freq) in pinyin_matches.into_iter().take(MAX_CANDIDATES - candidates.len()) {
            if seen.insert(text.clone()) {
                candidates.push(Candidate {
                    text,
                    source: CandidateSource::Pinyin,
                    score: 0.85 + score_val * 0.15,
                    frequency: freq,
                    consumed: None,
                });
            }
        }
    }

    // Sort and truncate.
    candidates.sort_by(|a, b| b.score.partial_cmp(&a.score).unwrap_or(std::cmp::Ordering::Equal));
    candidates.truncate(MAX_CANDIDATES);

    Ok(CandidateResponse {
        candidates,
        query: query.to_string(),
        elapsed_us: start.elapsed().as_micros(),
    })
}

fn candidate_source_for(entry: &Entry) -> CandidateSource {
    match entry.source.as_str() {
        "manual" | "imported" => CandidateSource::Manual,
        _ => CandidateSource::Learned,
    }
}

#[tauri::command]
pub fn record_input(
    app: State<'_, AppState>,
    session_id: String,
    context: Option<String>,
    typed: Option<String>,
    chosen: Option<String>,
    source: Option<String>,
) -> Result<(), String> {
    let (memory_arc, engine_arc) = extract(&app);
    let mut memory = memory_arc.lock();
    memory
        .record_input(
            &session_id,
            context.as_deref(),
            typed.as_deref(),
            chosen.as_deref(),
            source.as_deref(),
        )
        .map_err(|e| e.to_string())?;

    if let Some(word) = chosen.as_ref().filter(|w| !w.is_empty()) {
        let lang = CompletionEngine::detect_language(word);
        let lang_str = match lang {
            crate::engine::Language::Zh => "zh",
            crate::engine::Language::En => "en",
            crate::engine::Language::Code => "code",
            crate::engine::Language::Mixed => "mixed",
        };
        memory
            .upsert_entry(word, lang_str, "learned")
            .map_err(|e| e.to_string())?;
        let mut eng = engine_arc.lock();
        eng.insert(word, 1, lang_str.to_string());
    }
    if let (Some(prefix), Some(cand)) = (typed.as_ref(), chosen.as_ref()) {
        let _ = memory.record_feedback(prefix, cand, true);
    }
    Ok(())
}

#[tauri::command]
pub fn get_memory_stats(app: State<'_, AppState>) -> Result<MemoryStats, String> {
    let (memory_arc, _) = extract(&app);
    let memory = memory_arc.lock();
    Ok(MemoryStats {
        total_entries: memory.total_entries().unwrap_or(0),
        total_inputs: memory.total_inputs().unwrap_or(0),
        today_inputs: memory.today_inputs().unwrap_or(0),
        top_words: memory.top_entries(10).unwrap_or_default(),
        recently_added: memory.recent_entries(10).unwrap_or_default(),
    })
}

#[tauri::command]
pub fn get_recent_history(
    app: State<'_, AppState>,
    limit: Option<usize>,
) -> Result<Vec<HistoryRow>, String> {
    let (memory_arc, _) = extract(&app);
    let memory = memory_arc.lock();
    memory
        .recent_history(limit.unwrap_or(50))
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn import_dictionary(
    app: State<'_, AppState>,
    words: Vec<String>,
    language: Option<String>,
    source: Option<String>,
) -> Result<ImportResult, String> {
    let (memory_arc, _engine) = extract(&app);
    let mut memory = memory_arc.lock();
    memory
        .bulk_upsert(
            &words,
            &language.unwrap_or_else(|| "mixed".into()),
            &source.unwrap_or_else(|| "imported".into()),
        )
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn export_dictionary(app: State<'_, AppState>) -> Result<Vec<Entry>, String> {
    let (memory_arc, _) = extract(&app);
    let memory = memory_arc.lock();
    memory.export_entries().map_err(|e| e.to_string())
}

#[tauri::command]
pub fn set_llm_config(_app: State<'_, AppState>, _config: LlmConfig) -> Result<(), String> {
    // LLM re-ranker is plumbed in `lib.rs` via the engine; full hot-swap wiring
    // is part of M4. For now we accept and discard the config to keep the
    // command signature stable for the frontend.
    Ok(())
}

#[tauri::command]
pub fn forget_entry(app: State<'_, AppState>, content: String) -> Result<bool, String> {
    let (memory_arc, _engine) = extract(&app);
    let mut memory = memory_arc.lock();
    memory.forget_entry(&content).map_err(|e| e.to_string())
}

/// Seed the database with a small starter dictionary so the demo isn't empty.
#[tauri::command]
pub fn seed_demo_dictionary(app: State<'_, AppState>) -> Result<ImportResult, String> {
    let demo: Vec<&str> = vec![
        "你好", "你好世界", "今天", "明天", "昨天", "谢谢", "再见", "请问",
        "麻烦", "可以", "我们", "他们", "工作", "学习", "生活", "喜欢",
        "想要", "需要", "项目", "想法", "hello", "hello world", "hey there",
        "the quick brown fox", "function", "type4u", "input method",
        "memory", "completion", "candidate", "const", "let", "return",
        "import", "export", "async", "await", "impl", "struct", "enum",
        "pub", "println!", "console.log",
    ];
    let words: Vec<String> = demo.iter().map(|w| w.to_string()).collect();
    let (memory_arc, _engine) = extract(&app);
    let mut memory = memory_arc.lock();
    memory
        .bulk_upsert(&words, "mixed", "imported")
        .map_err(|e| e.to_string())
}
