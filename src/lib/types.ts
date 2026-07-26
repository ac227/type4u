// Shared TypeScript types mirroring the Rust side of the IPC.

export type CandidateSource = "rule" | "learned" | "llm" | "manual" | "pinyin";

export interface Candidate {
  text: string;
  source: CandidateSource;
  score: number;
  frequency: number;
  /** 拼音候选：本候选消耗的输入前缀（未消耗部分保留继续输入）。 */
  consumed?: string | null;
}

export interface CandidateResponse {
  candidates: Candidate[];
  query: string;
  elapsed_us: number;
}

export interface Entry {
  id: number;
  content: string;
  language: string;
  frequency: number;
  last_seen: number;
  source: string;
}

export interface HistoryRow {
  id: number;
  session_id: string;
  context: string | null;
  typed: string | null;
  chosen: string | null;
  source: string | null;
  timestamp: number;
}

export interface MemoryStats {
  total_entries: number;
  total_inputs: number;
  today_inputs: number;
  top_words: Entry[];
  recently_added: Entry[];
}

export interface ImportResult {
  inserted: number;
  skipped: number;
}

export interface LlmConfig {
  base_url: string;
  api_key: string;
  model: string;
  timeout_ms: number;
}

export function sourceLabel(s: CandidateSource): string {
  switch (s) {
    case "rule":    return "⚡ 规则";
    case "learned": return "📚 学过";
    case "llm":     return "🧠 LLM";
    case "manual":  return "✋ 手动";
    case "pinyin":  return "🔤 拼音";
    default:        return s;
  }
}

export function sourceClass(s: CandidateSource): string {
  switch (s) {
    case "rule":    return "badge badge-rule";
    case "learned": return "badge badge-learned";
    case "llm":     return "badge badge-llm";
    case "manual":  return "badge badge-manual";
    case "pinyin":  return "badge badge-pinyin";
    default:        return "badge";
  }
}
