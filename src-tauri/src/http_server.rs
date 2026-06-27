//! Background HTTP API server (127.0.0.1:18765) consumed by the IMK Swift layer.
//!
//! All endpoints mirror the Tauri IPC command surface but are accessed via
//! plain JSON-over-HTTP so the Swift side needs no Tauri dependency.

use std::collections::HashSet;
use std::sync::Arc;

use parking_lot::Mutex;
use tiny_http::{Response, Server};

use crate::engine::{Candidate, CandidateSource, CompletionEngine, Language};
use crate::memory::{Entry, HistoryRow, ImportResult, MemoryService};
use crate::pinyin;
use crate::pinyin_engine::PinyinEngine;

const MAX_CANDIDATES: usize = 8;
const PORT: u16 = 18765;

type SharedMemory = Arc<Mutex<MemoryService>>;
type SharedEngine = Arc<Mutex<CompletionEngine>>;

/// Global pinyin engine instance for pinyin → Chinese character conversion.
static PINYIN_ENGINE: std::sync::LazyLock<PinyinEngine, fn() -> PinyinEngine> =
    std::sync::LazyLock::new(PinyinEngine::new);

// ─── Helpers ──────────────────────────────────────────────────────────────────

fn json_error(msg: &str) -> Response<std::io::Cursor<Vec<u8>>> {
    let body = serde_json::json!({ "error": msg }).to_string();
    Response::from_string(body)
        .with_status_code(500)
        .with_header(
            tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"application/json"[..]).unwrap(),
        )
}

fn json_ok<T: serde::Serialize>(value: &T) -> Response<std::io::Cursor<Vec<u8>>> {
    let bytes = serde_json::to_vec(value).unwrap_or_default();
    Response::from_data(bytes)
        .with_status_code(200)
        .with_header(
            tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"application/json"[..]).unwrap(),
        )
        .with_header(
            tiny_http::Header::from_bytes(&b"Access-Control-Allow-Origin"[..], &b"*"[..]).unwrap(),
        )
}

fn read_body(request: &mut tiny_http::Request) -> Option<String> {
    let mut body = String::new();
    let _ = request.as_reader().read_to_string(&mut body).ok();
    if body.is_empty() {
        return None;
    }
    Some(body)
}

// ─── Core logic (duplicated from commands.rs so we don't need Tauri State) ─────

fn candidate_source_for(entry: &Entry) -> CandidateSource {
    match entry.source.as_str() {
        "manual" | "imported" => CandidateSource::Manual,
        _ => CandidateSource::Learned,
    }
}

#[derive(serde::Serialize)]
struct CandidateResponse {
    candidates: Vec<Candidate>,
    query: String,
    elapsed_us: u128,
}

fn get_candidates_logic(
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

    // Pinyin → Chinese character conversion
    let mut pinyin_results: Vec<(String, String)> = Vec::new();
    if PINYIN_ENGINE.is_pinyin(query) {
        pinyin_results = PINYIN_ENGINE.query_limited(query, MAX_CANDIDATES);
    }

    // 1) Trie prefix matches (only if not pure pinyin or if we need more candidates)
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
                score: 0.5 + (freq as f32).ln_1p() * 0.05,
                frequency: freq,
                consumed: None,
            });
        }
    }

    // 2) Long-term memory prefix matches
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

    // 3) Fuzzy fallback
    if candidates.len() < 3 {
        let fuzzy = engine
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

    // 4) Add pinyin results (single chars + combined phrases)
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

    // Sort and truncate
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

// ─── Router ────────────────────────────────────────────────────────────────────

fn handle_request(
    mut request: tiny_http::Request,
    memory: SharedMemory,
    engine: SharedEngine,
) {
    let raw_path = request.url().trim_start_matches('/');
    let path = raw_path.split('?').next().unwrap_or("");
    let method = request.method().as_str();

    // Route
    match (method, path) {
        // GET /health
        ("GET", "health") => {
            // Simple response without holding locks
            let body = r#"{"status":"ok","version":"0.1.0"}"#;
            let response = tiny_http::Response::from_string(body)
                .with_status_code(200)
                .with_header(
                    tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"application/json"[..]).unwrap(),
                );
            let _ = request.respond(response);
            return;
        }

        // GET /candidates?prefix=xxx&context=xxx
        ("GET", "candidates") | ("GET", "api/candidates") => {
            let url = request.url().to_string();
            let prefix = {
                let query = url.split('?').nth(1).unwrap_or("");
                let params: std::collections::HashMap<_, _> = form_urlencoded::parse(query.as_bytes()).into_owned().collect();
                params.get("prefix").cloned().unwrap_or_default()
            };
            
            let response_data = {
                let memory = memory.lock();
                let eng = engine.lock();
                get_candidates_logic(&memory, &eng, &prefix)
            };
            
            let body = serde_json::to_string(&response_data).unwrap_or_default();
            let response = tiny_http::Response::from_string(body)
                .with_status_code(200)
                .with_header(
                    tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"application/json"[..]).unwrap(),
                )
                .with_header(
                    tiny_http::Header::from_bytes(&b"Access-Control-Allow-Origin"[..], &b"*"[..]).unwrap(),
                );
            let _ = request.respond(response);
            return;
        }

        // POST /record  {session_id, context?, typed?, chosen?, source?}
        ("POST", "record") | ("POST", "api/record") => {
            #[derive(serde::Deserialize)]
            struct RecordPayload {
                session_id: String,
                context: Option<String>,
                typed: Option<String>,
                chosen: Option<String>,
                source: Option<String>,
            }
            if let Some(body) = read_body(&mut request) {
                if let Ok(payload) = serde_json::from_str::<RecordPayload>(&body) {
                    let mut memory = memory.lock();
                    let _ = memory.record_input(
                        &payload.session_id,
                        payload.context.as_deref(),
                        payload.typed.as_deref(),
                        payload.chosen.as_deref(),
                        payload.source.as_deref(),
                    );
                    if let Some(ref word) = payload.chosen {
                        if !word.is_empty() {
                            let lang = CompletionEngine::detect_language(word);
                            let lang_str = match lang {
                                Language::Zh => "zh",
                                Language::En => "en",
                                Language::Code => "code",
                                Language::Mixed => "mixed",
                            };
                            let _ = memory.upsert_entry(word, lang_str, "learned");
                        }
                    }
                    if let (Some(ref prefix), Some(ref chosen)) = (&payload.typed, &payload.chosen) {
                        let _ = memory.record_feedback(prefix, chosen, true);
                    }
                    let _ = request.respond(json_ok(&serde_json::json!({"ok": true})));
                    return;
                }
            }
            let _ = request.respond(json_error("invalid payload"));
            return;
        }

        // GET /stats
        ("GET", "stats") | ("GET", "api/stats") => {
            let memory = memory.lock();
            use crate::memory::MemoryStats;
            let stats = MemoryStats {
                total_entries: memory.total_entries().unwrap_or(0),
                total_inputs: memory.total_inputs().unwrap_or(0),
                today_inputs: memory.today_inputs().unwrap_or(0),
                top_words: memory.top_entries(10).unwrap_or_default(),
                recently_added: memory.recent_entries(10).unwrap_or_default(),
            };
            let _ = request.respond(json_ok(&stats));
            return;
        }

        // GET /history?limit=50
        ("GET", "history") | ("GET", "api/history") => {
            let params: std::collections::HashMap<_, _> = form_urlencoded::parse(
                request.url().split('?').nth(1).unwrap_or("").as_bytes(),
            )
            .into_owned()
            .collect();
            let limit: usize = params
                .get("limit")
                .and_then(|s| s.parse().ok())
                .unwrap_or(50);
            let memory = memory.lock();
            let rows: Vec<HistoryRow> = memory.recent_history(limit).unwrap_or_default();
            let _ = request.respond(json_ok(&rows));
            return;
        }

        // POST /import  {words:[...], language?, source?}
        ("POST", "import") | ("POST", "api/import") => {
            #[derive(serde::Deserialize)]
            struct ImportPayload {
                words: Vec<String>,
                language: Option<String>,
                source: Option<String>,
            }
            if let Some(body) = read_body(&mut request) {
                if let Ok(payload) = serde_json::from_str::<ImportPayload>(&body) {
                    let mut memory = memory.lock();
                    // Warm engine trie with new entries
                    let result = memory
                        .bulk_upsert(
                            &payload.words,
                            &payload.language.unwrap_or_else(|| "mixed".into()),
                            &payload.source.unwrap_or_else(|| "imported".into()),
                        )
                        .unwrap_or(ImportResult { inserted: 0, skipped: 0 });
                    // Note: we intentionally don't re-insert into the in-memory trie
                    // since bulk imports are rare and the engine re-warms from DB at startup.
                    let _ = request.respond(json_ok(&result));
                    return;
                }
            }
            let _ = request.respond(json_error("invalid payload"));
            return;
        }

        // POST /forget  {"content": "..."}
        ("POST", "forget") | ("POST", "api/forget") => {
            #[derive(serde::Deserialize)]
            struct ForgetPayload {
                content: String,
            }
            if let Some(body) = read_body(&mut request) {
                if let Ok(payload) = serde_json::from_str::<ForgetPayload>(&body) {
                    let mut memory = memory.lock();
                    let deleted = memory
                        .forget_entry(&payload.content)
                        .unwrap_or(false);
                    let _ = request.respond(json_ok(&serde_json::json!({ "deleted": deleted })));
                    return;
                }
            }
            let _ = request.respond(json_error("invalid payload"));
            return;
        }

        // GET /export
        ("GET", "export") | ("GET", "api/export") => {
            let memory = memory.lock();
            let entries: Vec<Entry> = memory.export_entries().unwrap_or_default();
            let _ = request.respond(json_ok(&entries));
            return;
        }

        // POST /seed
        ("POST", "seed") | ("POST", "api/seed") => {
            let demo: Vec<String> = vec![
                "你好".into(),
                "你好世界".into(),
                "今天".into(),
                "明天".into(),
                "昨天".into(),
                "谢谢".into(),
                "再见".into(),
                "请问".into(),
                "麻烦".into(),
                "可以".into(),
                "我们".into(),
                "他们".into(),
                "工作".into(),
                "学习".into(),
                "生活".into(),
                "喜欢".into(),
                "想要".into(),
                "需要".into(),
                "项目".into(),
                "想法".into(),
                "hello".into(),
                "hello world".into(),
                "hey there".into(),
                "the quick brown fox".into(),
                "function".into(),
                "type4u".into(),
                "input method".into(),
                "memory".into(),
                "completion".into(),
                "candidate".into(),
                "const".into(),
                "let".into(),
                "return".into(),
                "import".into(),
                "export".into(),
                "async".into(),
                "await".into(),
                "impl".into(),
                "struct".into(),
                "enum".into(),
                "pub".into(),
                "println!".into(),
                "console.log".into(),
            ];
            let mut memory = memory.lock();
            let result = memory.bulk_upsert(&demo, "mixed", "imported").unwrap_or(ImportResult { inserted: 0, skipped: 0 });
            let _ = request.respond(json_ok(&result));
            return;
        }

        // OPTIONS for CORS preflight
        ("OPTIONS", _) => {
            let mut response = Response::from_string("");
            response = response.with_status_code(204)
                .with_header(tiny_http::Header::from_bytes(&b"Access-Control-Allow-Origin"[..], &b"*"[..]).unwrap())
                .with_header(tiny_http::Header::from_bytes(&b"Access-Control-Allow-Methods"[..], &b"GET,POST,OPTIONS"[..]).unwrap())
                .with_header(tiny_http::Header::from_bytes(&b"Access-Control-Allow-Headers"[..], &b"Content-Type"[..]).unwrap());
            let _ = request.respond(response);
            return;
        }

        _ => {
            let _ = request.respond(json_error("not found"));
        }
    }
}

// ─── Entry point ─────────────────────────────────────────────────────────────

/// Starts the HTTP API server on 127.0.0.1:18765 in a background thread.
/// Returns the JoinHandle so the caller can optionally join on shutdown.
pub fn start(memory: SharedMemory, engine: SharedEngine) -> std::thread::JoinHandle<()> {
    let addr = format!("127.0.0.1:{}", PORT);
    let server = Server::http(&addr).expect("failed to bind HTTP server to 127.0.0.1:18765");
    // Lower the log level — we don't want every request polluting stdout
    eprintln!("[type4u] HTTP API listening on {}", addr);

    std::thread::spawn(move || {
        for request in server.incoming_requests() {
            handle_request(request, memory.clone(), engine.clone());
        }
    })
}
