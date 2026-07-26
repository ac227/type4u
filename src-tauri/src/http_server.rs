//! Background HTTP API server (127.0.0.1:18765) consumed by the IMK Swift layer.
//!
//! All endpoints mirror the Tauri IPC command surface but are accessed via
//! plain JSON-over-HTTP so the Swift side needs no Tauri dependency.

use std::sync::Arc;

use parking_lot::Mutex;
use tiny_http::{Response, Server};

use crate::candidates;
use crate::engine::{CompletionEngine, Language};
use crate::memory::{Entry, HistoryRow, ImportResult, MemoryService};

const PORT: u16 = 18765;

type SharedMemory = Arc<Mutex<MemoryService>>;
type SharedEngine = Arc<Mutex<CompletionEngine>>;

// ─── Helpers ──────────────────────────────────────────────────────────────────

fn json_response(body: String, status: u16) -> Response<std::io::Cursor<Vec<u8>>> {
    Response::from_string(body)
        .with_status_code(status)
        .with_header(
            tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"application/json"[..]).unwrap(),
        )
        .with_header(
            tiny_http::Header::from_bytes(&b"Access-Control-Allow-Origin"[..], &b"*"[..]).unwrap(),
        )
}

fn json_error(msg: &str, status: u16) -> Response<std::io::Cursor<Vec<u8>>> {
    json_response(serde_json::json!({ "error": msg }).to_string(), status)
}

fn json_ok<T: serde::Serialize>(value: &T) -> Response<std::io::Cursor<Vec<u8>>> {
    json_response(serde_json::to_string(value).unwrap_or_default(), 200)
}

fn read_body(request: &mut tiny_http::Request) -> Option<String> {
    let mut body = String::new();
    let _ = request.as_reader().read_to_string(&mut body).ok();
    if body.is_empty() {
        return None;
    }
    Some(body)
}

fn query_params(url: &str) -> std::collections::HashMap<String, String> {
    // splitn(2, …): only the FIRST '?' starts the query string — a literal
    // (legally unencoded) '?' inside a value must not truncate it.
    form_urlencoded::parse(url.splitn(2, '?').nth(1).unwrap_or("").as_bytes())
        .into_owned()
        .collect()
}

fn language_str(word: &str) -> &'static str {
    match CompletionEngine::detect_language(word) {
        Language::Zh => "zh",
        Language::En => "en",
        Language::Code => "code",
        Language::Mixed => "mixed",
    }
}

// ─── Router ────────────────────────────────────────────────────────────────────

fn handle_request(mut request: tiny_http::Request, memory: SharedMemory, engine: SharedEngine) {
    let path = request
        .url()
        .trim_start_matches('/')
        .split('?')
        .next()
        .unwrap_or("")
        .to_string();
    let method = request.method().as_str().to_string();

    match (method.as_str(), path.as_str()) {
        // GET /health
        ("GET", "health") => {
            let body = r#"{"status":"ok","version":"0.1.0"}"#.to_string();
            let _ = request.respond(json_response(body, 200));
        }

        // GET /candidates?prefix=xxx&context=xxx
        ("GET", "candidates") | ("GET", "api/candidates") => {
            let params = query_params(request.url());
            let prefix = params.get("prefix").cloned().unwrap_or_default();
            let context = params.get("context").cloned();

            let (mut response_data, llm_ctx) = {
                let memory = memory.lock();
                let eng = engine.lock();
                let response = candidates::generate(&memory, &eng, &prefix);
                (response, eng.llm_ctx())
            };
            // Re-rank outside the locks so a slow LLM can't stall other requests.
            if let Some((reranker, timeout_ms)) = llm_ctx {
                candidates::apply_llm_rerank(
                    &mut response_data,
                    reranker,
                    context.as_deref(),
                    timeout_ms,
                );
            }

            let _ = request.respond(json_ok(&response_data));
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
                    {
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
                                let _ = memory.upsert_entry(word, language_str(word), "learned");
                            }
                        }
                        if let (Some(ref prefix), Some(ref chosen)) =
                            (&payload.typed, &payload.chosen)
                        {
                            let _ = memory.record_feedback(prefix, chosen, true);
                        }
                    }
                    // Mirror the learned word into the in-memory engine so it
                    // is suggestible immediately (parity with the IPC path).
                    if let Some(ref word) = payload.chosen {
                        if !word.is_empty() {
                            let mut eng = engine.lock();
                            eng.insert(word, 1, language_str(word).to_string());
                        }
                    }
                    let _ = request.respond(json_ok(&serde_json::json!({"ok": true})));
                    return;
                }
            }
            let _ = request.respond(json_error("invalid payload", 400));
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
        }

        // GET /history?limit=50
        ("GET", "history") | ("GET", "api/history") => {
            let params = query_params(request.url());
            let limit: usize = params
                .get("limit")
                .and_then(|s| s.parse().ok())
                .unwrap_or(50);
            let memory = memory.lock();
            let rows: Vec<HistoryRow> = memory.recent_history(limit).unwrap_or_default();
            let _ = request.respond(json_ok(&rows));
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
                    let language = payload.language.unwrap_or_else(|| "mixed".into());
                    let source = payload.source.unwrap_or_else(|| "imported".into());
                    let result = {
                        let mut memory = memory.lock();
                        memory
                            .bulk_upsert(&payload.words, &language, &source)
                            .unwrap_or(ImportResult {
                                inserted: 0,
                                skipped: 0,
                            })
                    };
                    // Keep the in-memory engine in sync so imported words are
                    // usable immediately, not only after a restart.
                    let mut eng = engine.lock();
                    for word in &payload.words {
                        let trimmed = word.trim();
                        if !trimmed.is_empty() {
                            eng.insert(trimmed, 1, language.clone());
                        }
                    }
                    let _ = request.respond(json_ok(&result));
                    return;
                }
            }
            let _ = request.respond(json_error("invalid payload", 400));
        }

        // POST /forget  {"content": "..."}
        ("POST", "forget") | ("POST", "api/forget") => {
            #[derive(serde::Deserialize)]
            struct ForgetPayload {
                content: String,
            }
            if let Some(body) = read_body(&mut request) {
                if let Ok(payload) = serde_json::from_str::<ForgetPayload>(&body) {
                    let deleted = {
                        let mut memory = memory.lock();
                        memory.forget_entry(&payload.content).unwrap_or(false)
                    };
                    // Also purge from the in-memory structures.
                    engine.lock().remove(&payload.content);
                    let _ =
                        request.respond(json_ok(&serde_json::json!({ "deleted": deleted })));
                    return;
                }
            }
            let _ = request.respond(json_error("invalid payload", 400));
        }

        // GET /export
        ("GET", "export") | ("GET", "api/export") => {
            let memory = memory.lock();
            let entries: Vec<Entry> = memory.export_entries().unwrap_or_default();
            let _ = request.respond(json_ok(&entries));
        }

        // POST /seed
        ("POST", "seed") | ("POST", "api/seed") => {
            let demo = crate::demo_words();
            let result = {
                let mut memory = memory.lock();
                memory
                    .bulk_upsert(&demo, "mixed", "imported")
                    .unwrap_or(ImportResult {
                        inserted: 0,
                        skipped: 0,
                    })
            };
            let mut eng = engine.lock();
            for word in &demo {
                eng.insert(word, 1, "mixed".to_string());
            }
            let _ = request.respond(json_ok(&result));
        }

        // OPTIONS for CORS preflight
        ("OPTIONS", _) => {
            let response = Response::from_string("")
                .with_status_code(204)
                .with_header(
                    tiny_http::Header::from_bytes(&b"Access-Control-Allow-Origin"[..], &b"*"[..])
                        .unwrap(),
                )
                .with_header(
                    tiny_http::Header::from_bytes(
                        &b"Access-Control-Allow-Methods"[..],
                        &b"GET,POST,OPTIONS"[..],
                    )
                    .unwrap(),
                )
                .with_header(
                    tiny_http::Header::from_bytes(
                        &b"Access-Control-Allow-Headers"[..],
                        &b"Content-Type"[..],
                    )
                    .unwrap(),
                );
            let _ = request.respond(response);
        }

        _ => {
            let _ = request.respond(json_error("not found", 404));
        }
    }
}

// ─── Entry point ─────────────────────────────────────────────────────────────

/// Starts the HTTP API server on 127.0.0.1:18765 in a background thread.
/// Returns the JoinHandle so the caller can optionally join on shutdown.
///
/// A bind failure (e.g. the port is taken by another instance) is logged and
/// tolerated — the settings UI must still come up.
pub fn start(memory: SharedMemory, engine: SharedEngine) -> std::thread::JoinHandle<()> {
    let addr = format!("127.0.0.1:{}", PORT);
    std::thread::spawn(move || {
        let server = match Server::http(&addr) {
            Ok(server) => server,
            Err(e) => {
                eprintln!(
                    "[type4u] WARNING: failed to bind HTTP API on {addr}: {e}. \
                     The IMK input method will not receive candidates from this instance."
                );
                return;
            }
        };
        eprintln!("[type4u] HTTP API listening on {}", addr);
        for request in server.incoming_requests() {
            handle_request(request, memory.clone(), engine.clone());
        }
    })
}
