//! Tauri command handlers — the public IPC surface for the Svelte frontend.

use std::sync::Arc;

use parking_lot::Mutex;
use tauri::State;

use crate::candidates::{self, CandidateResponse};
use crate::engine::{CompletionEngine, Language, LlmConfig};
use crate::memory::{Entry, HistoryRow, ImportResult, MemoryService, MemoryStats};
use crate::AppState;

/// DB key under which the LLM configuration is persisted.
pub const LLM_CONFIG_KEY: &str = "llm_config";

fn extract<'a>(
    state: &'a State<'_, AppState>,
) -> (
    &'a Arc<Mutex<MemoryService>>,
    &'a Arc<Mutex<CompletionEngine>>,
) {
    (&state.memory, &state.engine)
}

fn language_str(word: &str) -> &'static str {
    match CompletionEngine::detect_language(word) {
        Language::Zh => "zh",
        Language::En => "en",
        Language::Code => "code",
        Language::Mixed => "mixed",
    }
}

#[tauri::command]
pub fn get_candidates(
    app: State<'_, AppState>,
    prefix: String,
    context: Option<String>,
) -> Result<CandidateResponse, String> {
    let (memory_arc, engine_arc) = extract(&app);

    let (mut response, llm_ctx) = {
        let memory = memory_arc.lock();
        let engine = engine_arc.lock();
        let response = candidates::generate(&memory, &engine, &prefix);
        (response, engine.llm_ctx())
    };

    // LLM re-ranking happens outside the locks — a slow network call must
    // never stall other candidate requests.
    if let Some((reranker, timeout_ms)) = llm_ctx {
        candidates::apply_llm_rerank(&mut response, reranker, context.as_deref(), timeout_ms);
    }

    Ok(response)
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
        let lang_str = language_str(word);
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
    let (memory_arc, engine_arc) = extract(&app);
    let language = language.unwrap_or_else(|| "mixed".into());
    let source = source.unwrap_or_else(|| "imported".into());
    let result = {
        let mut memory = memory_arc.lock();
        memory
            .bulk_upsert(&words, &language, &source)
            .map_err(|e| e.to_string())?
    };
    // Keep the in-memory engine in sync so imports are usable immediately,
    // not only after a restart.
    let mut engine = engine_arc.lock();
    for word in &words {
        let trimmed = word.trim();
        if !trimmed.is_empty() {
            engine.insert(trimmed, 1, language.clone());
        }
    }
    Ok(result)
}

#[tauri::command]
pub fn export_dictionary(app: State<'_, AppState>) -> Result<Vec<Entry>, String> {
    let (memory_arc, _) = extract(&app);
    let memory = memory_arc.lock();
    memory.export_entries().map_err(|e| e.to_string())
}

#[tauri::command]
pub fn set_llm_config(app: State<'_, AppState>, config: LlmConfig) -> Result<(), String> {
    let (memory_arc, engine_arc) = extract(&app);
    // Persist first so the config survives restarts…
    {
        let json = serde_json::to_string(&config).map_err(|e| e.to_string())?;
        let mut memory = memory_arc.lock();
        memory
            .set_config(LLM_CONFIG_KEY, &json)
            .map_err(|e| e.to_string())?;
    }
    // …then hot-swap the live re-ranker.
    engine_arc.lock().set_llm(config);
    Ok(())
}

#[tauri::command]
pub fn get_llm_config(app: State<'_, AppState>) -> Result<Option<LlmConfig>, String> {
    let (memory_arc, _) = extract(&app);
    let memory = memory_arc.lock();
    let json = memory.get_config(LLM_CONFIG_KEY).map_err(|e| e.to_string())?;
    Ok(json.and_then(|j| serde_json::from_str(&j).ok()))
}

/// Fire a real request against the configured endpoint so "测试连接"
/// actually tests something. Returns the probe suggestions on success.
#[tauri::command]
pub fn test_llm_config(config: LlmConfig) -> Result<Vec<String>, String> {
    candidates::probe_llm(config)
}

#[tauri::command]
pub fn forget_entry(app: State<'_, AppState>, content: String) -> Result<bool, String> {
    let (memory_arc, engine_arc) = extract(&app);
    let deleted = {
        let mut memory = memory_arc.lock();
        memory.forget_entry(&content).map_err(|e| e.to_string())?
    };
    // Forgetting must also purge the in-memory trie/frequency table —
    // otherwise the word keeps resurfacing until the next restart.
    engine_arc.lock().remove(&content);
    Ok(deleted)
}

/// Seed the database with a small starter dictionary so the demo isn't empty.
#[tauri::command]
pub fn seed_demo_dictionary(app: State<'_, AppState>) -> Result<ImportResult, String> {
    let words: Vec<String> = crate::demo_words();
    let (memory_arc, engine_arc) = extract(&app);
    let result = {
        let mut memory = memory_arc.lock();
        memory
            .bulk_upsert(&words, "mixed", "imported")
            .map_err(|e| e.to_string())?
    };
    let mut engine = engine_arc.lock();
    for word in &words {
        engine.insert(word, 1, "mixed".to_string());
    }
    Ok(result)
}
