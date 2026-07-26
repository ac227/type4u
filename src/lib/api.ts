// Typed IPC wrapper — mirrors the Rust command surface.
// All functions are no-ops when running outside of Tauri (e.g. vite dev in browser).

import type {
  CandidateResponse,
  Entry,
  HistoryRow,
  ImportResult,
  LlmConfig,
  MemoryStats,
} from "./types";

function isTauri(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in (window as any);
}

async function invoke<T>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  const { invoke } = await import("@tauri-apps/api/core");
  return invoke<T>(cmd, args);
}

// ── Public API ─────────────────────────────────────────────────────────────

export const api = {
  async getCandidates(prefix: string, context?: string): Promise<CandidateResponse> {
    if (!isTauri()) return { candidates: [], query: "", elapsed_us: 0 };
    return invoke("get_candidates", { prefix, context });
  },

  async recordInput(
    sessionId: string,
    context: string | null,
    typed: string | null,
    chosen: string | null,
    source: string | null,
  ): Promise<void> {
    if (!isTauri()) return;
    await invoke("record_input", { sessionId, context, typed, chosen, source });
  },

  async getMemoryStats(): Promise<MemoryStats> {
    if (!isTauri()) return { total_entries: 0, total_inputs: 0, today_inputs: 0, top_words: [], recently_added: [] };
    return invoke("get_memory_stats");
  },

  async getRecentHistory(limit = 50): Promise<HistoryRow[]> {
    if (!isTauri()) return [];
    return invoke("get_recent_history", { limit });
  },

  async importDictionary(words: string[], language?: string, source?: string): Promise<ImportResult> {
    if (!isTauri()) return { inserted: 0, skipped: 0 };
    return invoke("import_dictionary", { words, language, source });
  },

  async exportDictionary(): Promise<Entry[]> {
    if (!isTauri()) return [];
    return invoke("export_dictionary");
  },

  async setLlmConfig(config: LlmConfig): Promise<void> {
    if (!isTauri()) return;
    await invoke("set_llm_config", { config });
  },

  async getLlmConfig(): Promise<LlmConfig | null> {
    if (!isTauri()) return null;
    return invoke("get_llm_config");
  },

  /** 真正请求一次配置的 LLM 端点，成功返回探测得到的候选。 */
  async testLlmConfig(config: LlmConfig): Promise<string[]> {
    if (!isTauri()) throw new Error("仅在 Tauri 应用内可用");
    return invoke("test_llm_config", { config });
  },

  async forgetEntry(content: string): Promise<boolean> {
    if (!isTauri()) return false;
    return invoke("forget_entry", { content });
  },

  async seedDemoDictionary(): Promise<ImportResult> {
    if (!isTauri()) return { inserted: 47, skipped: 0 };
    return invoke("seed_demo_dictionary");
  },
};
