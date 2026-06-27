<script lang="ts">
  import { api } from "./api";
  import { status } from "./stores";
  import type { Entry } from "./types";

  let phrases = $state<Entry[]>([]);
  let loading = $state(true);
  let editingText = $state("");
  let editingLang = $state("mixed");
  let search = $state("");

  const LANGUAGES = [
    { value: "zh", label: "中文" },
    { value: "en", label: "英文" },
    { value: "code", label: "代码" },
    { value: "mixed", label: "混合" },
  ];

  async function loadPhrases() {
    loading = true;
    try {
      const entries = await api.exportDictionary();
      phrases = entries;
    } catch (e) {
      status.set(`加载失败: ${(e as Error).message}`);
    }
    loading = false;
  }

  async function addPhrase() {
    const word = editingText.trim();
    if (!word) return;
    try {
      const res = await api.importDictionary([word], editingLang, "manual");
      editingText = "";
      await loadPhrases();
      status.set(`添加成功 (新增 ${res.inserted})`);
    } catch (e) {
      status.set(`添加失败: ${(e as Error).message}`);
    }
  }

  async function removePhrase(content: string) {
    try {
      await api.forgetEntry(content);
      phrases = phrases.filter(p => p.content !== content);
      status.set(`已删除: ${content}`);
    } catch (e) {
      status.set(`删除失败: ${(e as Error).message}`);
    }
  }

  function handleKeydown(e: KeyboardEvent) {
    if (e.key === "Enter") addPhrase();
  }

  let filtered = $derived(
    search
      ? phrases.filter(p => p.content.includes(search))
      : phrases
  );

  function langLabel(l: string): string {
    return LANGUAGES.find(x => x.value === l)?.label ?? l;
  }

  import { onMount } from "svelte";
  onMount(() => { loadPhrases(); });
</script>

<section class="phrase-manager">
  <header>
    <h3>自定义短语</h3>
    <span class="count">{phrases.length} 条</span>
  </header>

  <div class="add-row">
    <input
      type="text"
      bind:value={editingText}
      onkeydown={handleKeydown}
      placeholder="输入新短语…"
      class="phrase-input"
    />
    <select bind:value={editingLang}>
      {#each LANGUAGES as l}
        <option value={l.value}>{l.label}</option>
      {/each}
    </select>
    <button class="primary" onclick={addPhrase}>添加</button>
  </div>

  {#if phrases.length > 10}
    <input
      type="search"
      bind:value={search}
      placeholder="搜索短语…"
      class="search-input"
    />
  {/if}

  {#if loading}
    <p class="empty">加载中…</p>
  {:else if filtered.length === 0}
    <p class="empty">
      {phrases.length === 0 ? "还没有自定义短语。" : "没有找到匹配的结果。"}
    </p>
  {:else}
    <ul class="phrase-list">
      {#each filtered as phrase (phrase.id)}
        <li>
          <span class="phrase-text">{phrase.content}</span>
          <span class="lang-tag">{langLabel(phrase.language)}</span>
          {#if phrase.frequency > 1}
            <span class="freq-tag">×{phrase.frequency}</span>
          {/if}
          <button class="danger" onclick={() => removePhrase(phrase.content)} title="删除">×</button>
        </li>
      {/each}
    </ul>
  {/if}
</section>

<style>
  .phrase-manager {
    display: flex;
    flex-direction: column;
    gap: 10px;
  }

  header {
    display: flex;
    align-items: center;
    justify-content: space-between;
  }

  h3 {
    font-size: 12px;
    text-transform: uppercase;
    letter-spacing: 0.05em;
    color: var(--text2);
    margin: 0;
  }

  .count {
    font-size: 11px;
    color: var(--text2);
    background: var(--surface2);
    padding: 2px 8px;
    border-radius: 10px;
  }

  .add-row {
    display: flex;
    gap: 6px;
  }

  .phrase-input {
    flex: 1;
    min-width: 0;
  }

  .search-input {
    width: 100%;
  }

  select {
    padding: 6px 8px;
    background: var(--surface2);
    border: 1px solid var(--border);
    border-radius: 6px;
    color: var(--text);
    font-size: 12px;
    cursor: pointer;
  }

  input {
    padding: 7px 10px;
    background: var(--surface2);
    border: 1px solid var(--border);
    border-radius: 6px;
    color: var(--text);
    font-size: 13px;
    transition: border-color 0.15s;
  }

  input:focus {
    outline: none;
    border-color: var(--accent);
  }

  input::placeholder {
    color: var(--text2);
    opacity: 0.5;
  }

  .phrase-list {
    list-style: none;
    display: flex;
    flex-direction: column;
    gap: 3px;
    max-height: 240px;
    overflow-y: auto;
    padding-right: 2px;
  }

  .phrase-list::-webkit-scrollbar {
    width: 4px;
  }

  .phrase-list::-webkit-scrollbar-thumb {
    background: var(--border);
    border-radius: 2px;
  }

  .phrase-list li {
    display: flex;
    align-items: center;
    gap: 6px;
    padding: 5px 8px;
    background: var(--surface2);
    border-radius: 5px;
    font-size: 13px;
  }

  .phrase-text {
    flex: 1;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .lang-tag {
    font-size: 10px;
    color: var(--text2);
    background: var(--surface);
    padding: 1px 5px;
    border-radius: 3px;
  }

  .freq-tag {
    font-size: 10px;
    color: var(--accent);
    font-family: var(--mono);
  }

  .empty {
    color: var(--text2);
    font-size: 12px;
    font-style: italic;
    padding: 8px 4px;
  }
</style>
