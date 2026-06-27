// Reactive Svelte stores shared across components.

import { writable } from "svelte/store";
import type { Candidate, CandidateResponse, MemoryStats, HistoryRow } from "./types";
import { api } from "./api";

export const candidates = writable<Candidate[]>([]);
export const activeQuery = writable<string>("");
export const lastLatencyUs = writable<number>(0);
export const selectedIndex = writable<number>(0);

export const memoryStats = writable<MemoryStats | null>(null);
export const recentHistory = writable<HistoryRow[]>([]);

export const status = writable<string>("就绪");
export const isLoading = writable<boolean>(false);

export const sessionId = (() => {
  const id = `s-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
  return writable<string>(id);
})();

// Debounced request scheduler for get_candidates.
let pending: number | undefined;
export function requestCandidates(prefix: string) {
  if (pending) window.clearTimeout(pending);
  pending = window.setTimeout(async () => {
    isLoading.set(true);
    try {
      const res = await api.getCandidates(prefix);
      candidates.set(res.candidates);
      activeQuery.set(res.query);
      lastLatencyUs.set(res.elapsed_us);
      selectedIndex.set(0);
    } catch (e) {
      status.set(`补全失败: ${(e as Error).message}`);
      candidates.set([]);
    } finally {
      isLoading.set(false);
    }
  }, 60);
}

export async function refreshStats() {
  try {
    const stats = await api.getMemoryStats();
    memoryStats.set(stats);
  } catch (e) {
    status.set(`读取统计失败: ${(e as Error).message}`);
  }
}

export async function refreshHistory() {
  try {
    const history = await api.getRecentHistory(30);
    recentHistory.set(history);
  } catch (e) {
    // Silent — history is non-critical.
  }
}

export function moveSelection(delta: number, total: number) {
  selectedIndex.update((i) => {
    if (total === 0) return 0;
    return (i + delta + total) % total;
  });
}

