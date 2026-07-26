<script lang="ts">
  import { memoryStats, recentHistory, refreshStats, refreshHistory, status } from "./stores";
  import { api } from "./api";
  import LlmConfigPanel from "./LlmConfigPanel.svelte";
  import PhraseManager from "./PhraseManager.svelte";
  import type { Entry } from "./types";

  let activeTab = $state<"memory" | "llm" | "phrases">("memory");

  async function handleSeed() {
    status.set("正在植入演示词库...");
    try {
      const res = await api.seedDemoDictionary();
      status.set("演示词库就绪 (新增 " + res.inserted + " 词)");
      await refreshStats();
    } catch (e) {
      status.set("植入失败: " + (e as Error).message);
    }
  }

  async function handleForget(content: string) {
    try {
      await api.forgetEntry(content);
      await refreshStats();
      await refreshHistory();
      status.set("已遗忘: " + content);
    } catch (e) {
      status.set("遗忘失败: " + (e as Error).message);
    }
  }

  async function handleExport() {
    try {
      const entries = await api.exportDictionary();
      const blob = new Blob([JSON.stringify(entries, null, 2)], { type: "application/json" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `type4u-dictionary-${Date.now()}.json`;
      a.click();
      URL.revokeObjectURL(url);
      status.set("已导出 " + entries.length + " 词条");
    } catch (e) {
      status.set("导出失败: " + (e as Error).message);
    }
  }

  async function handleImport() {
    const input = document.createElement("input");
    input.type = "file";
    input.accept = ".txt,.json,.csv";
    input.onchange = async () => {
      const file = input.files?.[0];
      if (!file) return;
      const text = await file.text();
      let words: string[];
      if (file.name.endsWith(".json")) {
        try {
          const parsed = JSON.parse(text);
          // 兼容三种格式：字符串数组、{words:[...]}、以及本应用导出的
          // Entry 对象数组（取其 content 字段）。
          const list: unknown[] = Array.isArray(parsed) ? parsed : parsed.words ?? [];
          words = list
            .map((x) =>
              typeof x === "string"
                ? x
                : x != null && typeof x === "object" && "content" in x
                  ? String((x as { content: unknown }).content)
                  : ""
            )
            .filter(Boolean);
        } catch {
          status.set("JSON 解析失败");
          return;
        }
      } else if (file.name.endsWith(".csv")) {
        words = text.split(/[,\n]/).map((w) => w.trim()).filter(Boolean);
      } else {
        words = text.split(/\s+/).map((w) => w.trim()).filter(Boolean);
      }
      try {
        const res = await api.importDictionary(words, "mixed", "imported");
        status.set("导入完成 (新增 " + res.inserted + ", 跳过 " + res.skipped + ")");
        await refreshStats();
      } catch (e) {
        status.set("导入失败: " + (e as Error).message);
      }
    };
    input.click();
  }

  function formatTime(ts: number): string {
    const d = new Date(ts * 1000);
    return d.toLocaleTimeString("zh-CN", { hour: "2-digit", minute: "2-digit", second: "2-digit" });
  }

  function langLabel(l: string): string {
    return { zh: "中文", en: "英文", code: "代码", mixed: "混合" }[l] ?? l;
  }
</script>

<aside class="panel">
  <header>
    <h2>记忆面板</h2>
    <button class="primary" onclick={handleSeed}>植入演示词库</button>
  </header>

  <nav class="tabs">
    <button class:active={activeTab === "memory"} onclick={() => { activeTab = "memory"; }}>
      记忆
    </button>
    <button class:active={activeTab === "llm"} onclick={() => { activeTab = "llm"; }}>
      AI 配置
    </button>
    <button class:active={activeTab === "phrases"} onclick={() => { activeTab = "phrases"; }}>
      短语
    </button>
  </nav>

  {#if activeTab === "llm"}
    <LlmConfigPanel />
  {:else if activeTab === "phrases"}
    <PhraseManager />
  {:else}
  {#if $memoryStats}
    <section class="stats">
      <div class="stat">
        <div class="num">{$memoryStats.total_entries}</div>
        <div class="label">总词条</div>
      </div>
      <div class="stat">
        <div class="num">{$memoryStats.today_inputs}</div>
        <div class="label">今日输入</div>
      </div>
      <div class="stat">
        <div class="num">{$memoryStats.total_inputs}</div>
        <div class="label">累计输入</div>
      </div>
    </section>

    <section>
      <h3>Top 10 高频</h3>
      {#if $memoryStats.top_words.length === 0}
        <p class="empty">还没有数据。试着在输入框里打字吧。</p>
      {:else}
        <ol class="ranked">
          {#each $memoryStats.top_words as entry (entry.id)}
            <li>
              <span class="word">{entry.content}</span>
              <span class="freq-tag">×{entry.frequency}</span>
              <span class="badge badge-learned">{langLabel(entry.language)}</span>
              <button class="danger" onclick={() => handleForget(entry.content)} title="遗忘该词">×</button>
            </li>
          {/each}
        </ol>
      {/if}
    </section>

    <section>
      <h3>最近 30 次输入</h3>
      {#if $recentHistory.length === 0}
        <p class="empty">还没有输入历史。</p>
      {:else}
        <ul class="history">
          {#each $recentHistory as h (h.id)}
            <li>
              <span class="time">{formatTime(h.timestamp)}</span>
              <span class="typed">{h.typed ?? ""}</span>
              <span class="arrow">→</span>
              <span class="chosen">{h.chosen ?? ""}</span>
            </li>
          {/each}
        </ul>
      {/if}
    </section>

    <section class="actions">
      <button onclick={handleImport}>导入词库</button>
      <button onclick={handleExport}>导出词库</button>
    </section>
  {:else}
    <p class="empty">加载中…</p>
  {/if}
  {/if}
</aside>

<style>
  .panel {
    display: flex;
    flex-direction: column;
    height: 100%;
    background: var(--surface);
    border-left: 1px solid var(--border);
    padding: 14px;
    gap: 16px;
    overflow-y: auto;
  }
  header {
    display: flex;
    justify-content: space-between;
    align-items: center;
  }
  h2 { font-size: 16px; font-weight: 600; }
  h3 {
    font-size: 12px;
    text-transform: uppercase;
    letter-spacing: 0.05em;
    color: var(--text2);
    margin-bottom: 8px;
  }
  section { display: flex; flex-direction: column; gap: 6px; }

  .stats {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: 8px;
  }
  .stat {
    background: var(--surface2);
    border-radius: var(--radius);
    padding: 10px;
    text-align: center;
  }
  .num {
    font-size: 20px;
    font-weight: 700;
    color: var(--accent);
    font-family: var(--mono);
  }
  .label {
    font-size: 11px;
    color: var(--text2);
    margin-top: 2px;
  }

  .ranked { list-style: none; display: flex; flex-direction: column; gap: 4px; }
  .ranked li {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 5px 8px;
    background: var(--surface2);
    border-radius: 6px;
    font-size: 13px;
  }
  .ranked li .word { flex: 1; }
  .ranked li button {
    padding: 2px 6px;
    font-size: 11px;
  }

  .history {
    list-style: none;
    display: flex;
    flex-direction: column;
    gap: 2px;
    font-size: 12px;
  }
  .history li {
    display: flex;
    gap: 6px;
    align-items: center;
    padding: 3px 6px;
    border-radius: 4px;
  }
  .history li:hover { background: var(--surface2); }
  .time { color: var(--text2); font-family: var(--mono); font-size: 10px; min-width: 56px; }
  .typed { color: var(--text2); }
  .arrow { color: var(--text2); }
  .chosen { color: var(--accent); font-weight: 500; }

  .actions {
    flex-direction: row;
    gap: 8px;
    margin-top: auto;
    padding-top: 12px;
    border-top: 1px solid var(--border);
  }
  .actions button { flex: 1; }

  .tabs {
    display: flex;
    gap: 4px;
    background: var(--surface2);
    border-radius: var(--radius);
    padding: 3px;
  }
  .tabs button {
    flex: 1;
    padding: 6px 12px;
    font-size: 12px;
    font-weight: 500;
    border-radius: 5px;
    background: transparent;
    border: none;
    color: var(--text2);
    cursor: pointer;
    transition: background 0.15s, color 0.15s;
  }
  .tabs button:hover {
    background: var(--surface);
    color: var(--text);
  }
  .tabs button.active {
    background: var(--accent);
    color: white;
  }

  .empty {
    color: var(--text2);
    font-size: 12px;
    font-style: italic;
    padding: 8px 4px;
  }
</style>
