//! Headless smoke harness: boots the real HTTP API server against an
//! in-memory database so the endpoint contract can be exercised with curl,
//! without launching the Tauri GUI.
//!
//! Usage: cargo run --example http_smoke

use std::sync::Arc;

use parking_lot::Mutex;
use type4u_lib::{demo_words, engine::CompletionEngine, http_server, memory::MemoryService};

fn main() {
    let mut memory =
        MemoryService::open(std::path::Path::new(":memory:")).expect("open in-memory db");
    let demo = demo_words();
    memory.bulk_upsert(&demo, "mixed", "imported").expect("seed");

    let mut engine = CompletionEngine::new();
    for word in &demo {
        engine.insert(word, 1, "mixed".to_string());
    }

    let handle = http_server::start(Arc::new(Mutex::new(memory)), Arc::new(Mutex::new(engine)));
    println!("http_smoke: server thread started, press Ctrl-C to stop");
    let _ = handle.join();
}
