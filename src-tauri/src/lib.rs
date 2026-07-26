use std::sync::Arc;

use parking_lot::Mutex;
use tauri::Manager;

pub mod candidates;
pub mod engine;
pub mod http_server;
pub mod ipc;
pub mod memory;
pub mod pinyin;
pub mod pinyin_engine;

use memory::MemoryService;

/// Application state shared across Tauri commands.
pub struct AppState {
    pub memory: Arc<Mutex<MemoryService>>,
    pub engine: Arc<Mutex<engine::CompletionEngine>>,
}

/// The starter dictionary used by first-run seeding and the /seed endpoints.
pub fn demo_words() -> Vec<String> {
    [
        "你好", "你好世界", "今天", "明天", "昨天", "谢谢", "再见",
        "请问", "麻烦", "可以", "我们", "他们", "工作", "学习",
        "生活", "喜欢", "想要", "需要", "项目", "想法",
        "hello", "hello world", "hey there", "the quick brown fox",
        "function", "type4u", "input method", "memory",
        "completion", "candidate", "const", "let", "return",
        "import", "export", "async", "await", "impl", "struct",
        "enum", "pub", "println!", "console.log",
    ]
    .into_iter()
    .map(String::from)
    .collect()
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .setup(|app| {
            // Resolve a writable data directory for SQLite.
            let data_dir = app
                .path()
                .app_data_dir()
                .expect("failed to resolve app data dir");
            std::fs::create_dir_all(&data_dir).ok();
            let db_path = data_dir.join("type4u.db");

            let memory = MemoryService::open(&db_path)
                .expect("failed to open memory database");

            // Warm the in-memory trie from existing entries.
            let entries = memory.all_entries().expect("failed to load entries");
            let mut engine = engine::CompletionEngine::new();
            for entry in &entries {
                engine.insert(&entry.content, entry.frequency as u32, entry.language.clone());
            }

            // Restore the persisted LLM config (if any) so the re-ranker
            // survives restarts.
            if let Ok(Some(json)) = memory.get_config(ipc::commands::LLM_CONFIG_KEY) {
                if let Ok(config) = serde_json::from_str::<engine::LlmConfig>(&json) {
                    engine.set_llm(config);
                }
            }

            let memory_arc = Arc::new(Mutex::new(memory));
            let engine_arc = Arc::new(Mutex::new(engine));

            // Seed demo dictionary if the DB is empty.
            {
                let is_empty = memory_arc.lock().total_entries().unwrap_or(0) == 0;
                if is_empty {
                    let demo = demo_words();
                    let _ = memory_arc.lock().bulk_upsert(&demo, "mixed", "imported");
                    let mut eng = engine_arc.lock();
                    for word in &demo {
                        eng.insert(word, 1, "mixed".to_string());
                    }
                }
            }

            // Start the background HTTP API server consumed by the IMK layer.
            let _http_handle = http_server::start(memory_arc.clone(), engine_arc.clone());

            app.manage(AppState {
                memory: memory_arc,
                engine: engine_arc,
            });

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            ipc::commands::get_candidates,
            ipc::commands::record_input,
            ipc::commands::get_memory_stats,
            ipc::commands::import_dictionary,
            ipc::commands::export_dictionary,
            ipc::commands::set_llm_config,
            ipc::commands::get_llm_config,
            ipc::commands::test_llm_config,
            ipc::commands::get_recent_history,
            ipc::commands::forget_entry,
            ipc::commands::seed_demo_dictionary,
        ])
        .run(tauri::generate_context!())
        .expect("error while running tauri application");
}
