<script lang="ts">
  import { onMount } from "svelte";
  import CandidateOverlay from "./lib/CandidateOverlay.svelte";
  import MemoryPanel from "./lib/MemoryPanel.svelte";
  import {
    candidates,
    requestCandidates,
    refreshStats,
    refreshHistory,
    status,
    lastLatencyUs,
    activeQuery,
    sessionId,
    selectedIndex,
    moveSelection,
  } from "./lib/stores";
  import { api } from "./lib/api";
  import type { Candidate } from "./lib/types";

  let input = $state("");
  let inputEl: HTMLTextAreaElement | null = $state(null);
  let caret = $state(0);

  onMount(async () => {
    // 首次运行的演示词库由 Rust 端在数据库为空时植入，
    // 这里不再每次启动都调用 seed（会污染词频统计）。
    await refreshStats();
    await refreshHistory();
    inputEl?.focus();
  });

  function syncCaret() {
    if (inputEl) caret = inputEl.selectionStart ?? input.length;
  }

  function onInput() {
    syncCaret();
    // 只用光标前的文本取查询，避免在文中编辑时用到光标后的内容。
    requestCandidates(input.slice(0, caret));
  }

  async function acceptCandidate(cand: Candidate) {
    const query = $activeQuery;
    if (!query) return;
    const queryStart = caret - query.length;
    const before = input.slice(0, queryStart);
    const after = input.slice(caret);
    // 拼音候选可能只消耗查询的一部分（如 "nihao" 选"你"只消耗 "ni"），
    // 未消耗的拼音保留在光标后继续输入。
    const consumedLen =
      cand.consumed != null && query.startsWith(cand.consumed)
        ? cand.consumed.length
        : query.length;
    const leftover = query.slice(consumedLen);
    const newText = before + cand.text + leftover + after;
    const newCaret = before.length + cand.text.length + leftover.length;

    try {
      await api.recordInput(
        $sessionId,
        newText.slice(Math.max(0, before.length - 32), before.length),
        query,
        cand.text,
        cand.source
      );
    } catch (e) {
      status.set(`记录失败: ${(e as Error).message}`);
    }

    input = newText;
    caret = newCaret;
    requestCandidates(newText.slice(0, newCaret));
    refreshStats();
    refreshHistory();
    queueMicrotask(() => {
      inputEl?.focus();
      inputEl?.setSelectionRange(newCaret, newCaret);
    });
  }

  function onKeyDown(e: KeyboardEvent) {
    if ($candidates.length === 0) return;
    if (e.key === "Enter") {
      e.preventDefault();
      const cand = $candidates[$selectedIndex];
      if (cand) acceptCandidate(cand);
    } else if (e.key === "Escape") {
      e.preventDefault();
      candidates.set([]);
    } else if (e.key === "ArrowDown") {
      e.preventDefault();
      moveSelection(1, $candidates.length);
    } else if (e.key === "ArrowUp") {
      e.preventDefault();
      moveSelection(-1, $candidates.length);
    } else if (e.key >= "1" && e.key <= "9" && !e.shiftKey) {
      // 数字键上屏（与 IMK 层一致）
      const idx = Number(e.key) - 1;
      const cand = $candidates[idx];
      if (cand) {
        e.preventDefault();
        acceptCandidate(cand);
      }
    }
  }

  function languageLabel(): string {
    if (!$activeQuery) return "—";
    if (/[\u4e00-\u9fff]/.test($activeQuery)) return "中文";
    if (/[a-zA-Z]/.test($activeQuery) && /[(){}=;]/.test($activeQuery)) return "代码";
    if (/[a-zA-Z]/.test($activeQuery)) return "英文";
    return "混合";
  }
</script>

<main>
  <div class="workspace">
    <header class="topbar">
      <div class="brand">
        <span class="logo">⌨️</span>
        <span class="title">Type4u</span>
        <span class="subtitle">带终身记忆的智能输入法</span>
      </div>
      <div class="badges">
        <span class="badge badge-rule">⚡ 规则引擎</span>
        <span class="badge badge-learned">📚 终身记忆</span>
        <span class="badge badge-llm">🧠 LLM 增强</span>
      </div>
    </header>

    <div class="editor">
      <textarea
        bind:this={inputEl}
        bind:value={input}
        oninput={onInput}
        onkeydown={onKeyDown}
        onselect={syncCaret}
        onclick={syncCaret}
        onkeyup={syncCaret}
        placeholder="开始打字，候选词会自动弹出…（中英代码混合均可）"
        spellcheck="false"
        autocomplete="off"
      ></textarea>

      <div class="overlay-slot">
        <CandidateOverlay onaccept={acceptCandidate} />
      </div>

      <div class="hint-row">
        <span>查询: <code>{$activeQuery || "—"}</code></span>
        <span>语言: {languageLabel()}</span>
        <span>延迟: {$lastLatencyUs} μs</span>
        <span>状态: {$status}</span>
      </div>
    </div>
  </div>

  <MemoryPanel />
</main>

<style>
  main {
    display: grid;
    grid-template-columns: 1fr 340px;
    height: 100vh;
    background: var(--bg);
  }

  .workspace {
    display: flex;
    flex-direction: column;
    height: 100%;
    overflow: hidden;
  }

  .topbar {
    display: flex;
    justify-content: space-between;
    align-items: center;
    padding: 12px 20px;
    border-bottom: 1px solid var(--border);
    background: var(--surface);
  }
  .brand {
    display: flex;
    align-items: baseline;
    gap: 10px;
  }
  .logo { font-size: 20px; }
  .title {
    font-size: 18px;
    font-weight: 700;
    color: var(--text);
  }
  .subtitle {
    color: var(--text2);
    font-size: 12px;
  }
  .badges {
    display: flex;
    gap: 6px;
  }

  .editor {
    flex: 1;
    display: flex;
    flex-direction: column;
    padding: 20px;
    gap: 12px;
    overflow: hidden;
  }

  textarea {
    flex: 1;
    resize: none;
    font-size: 16px;
    line-height: 1.6;
    padding: 16px;
    background: var(--surface);
    user-select: text;
  }

  .overlay-slot {
    min-height: 0;
  }

  .hint-row {
    display: flex;
    gap: 18px;
    font-size: 12px;
    color: var(--text2);
    font-family: var(--mono);
    padding: 6px 0;
    border-top: 1px solid var(--border);
  }
  .hint-row code {
    background: var(--surface2);
    padding: 1px 6px;
    border-radius: 3px;
    color: var(--accent);
  }
</style>
