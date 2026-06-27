<script lang="ts">
  import { candidates, selectedIndex, moveSelection } from "./stores";
  import { sourceClass, sourceLabel, type Candidate } from "./types";

  function handleKey(e: KeyboardEvent) {
    if ($candidates.length === 0) return;
    if (e.key === "ArrowDown") {
      e.preventDefault();
      moveSelection(1, $candidates.length);
    } else if (e.key === "ArrowUp") {
      e.preventDefault();
      moveSelection(-1, $candidates.length);
    }
  }

  function selectItem(idx: number) {
    selectedIndex.set(idx);
  }
</script>

<svelte:window on:keydown={handleKey} />

{#if $candidates.length > 0}
  <div class="overlay" role="listbox" aria-label="候选词">
    <div class="overlay-header">
      <span class="title">候选</span>
      <span class="hint">↑↓ 选择 · Enter 确认 · Esc 关闭</span>
    </div>
    <ul>
      {#each $candidates as cand, idx (cand.text + idx)}
        <li
          class="row"
          class:selected={idx === $selectedIndex}
          on:click={() => selectItem(idx)}
          on:mouseenter={() => selectItem(idx)}
          on:keydown={(e) => { if (e.key === 'Enter' || e.key === ' ') selectItem(idx); }}
          role="option"
          tabindex="0"
          aria-selected={idx === $selectedIndex}
        >
          <span class="index">{idx + 1}</span>
          <span class="text">{cand.text}</span>
          <span class="meta">
            <span class={sourceClass(cand.source)}>{sourceLabel(cand.source)}</span>
            <span class="freq-tag">×{cand.frequency}</span>
          </span>
        </li>
      {/each}
    </ul>
  </div>
{/if}

<style>
  .overlay {
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: var(--radius);
    box-shadow: 0 8px 24px rgba(0, 0, 0, 0.4);
    overflow: hidden;
    user-select: none;
  }
  .overlay-header {
    display: flex;
    justify-content: space-between;
    align-items: center;
    padding: 6px 10px;
    background: var(--surface2);
    border-bottom: 1px solid var(--border);
    font-size: 11px;
    color: var(--text2);
  }
  .title { font-weight: 600; color: var(--text); }
  .hint  { font-family: var(--mono); font-size: 10px; }

  ul { list-style: none; padding: 2px 0; max-height: 240px; overflow-y: auto; }

  .row {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 6px 10px;
    cursor: pointer;
    transition: background 0.1s;
  }
  .row:hover, .row.selected {
    background: color-mix(in srgb, var(--accent) 15%, transparent);
  }
  .row.selected {
    background: color-mix(in srgb, var(--accent) 25%, transparent);
    border-left: 2px solid var(--accent);
    padding-left: 8px;
  }
  .index {
    width: 18px;
    text-align: right;
    color: var(--text2);
    font-family: var(--mono);
    font-size: 11px;
  }
  .text {
    flex: 1;
    font-size: 14px;
  }
  .meta {
    display: flex;
    align-items: center;
    gap: 6px;
  }
</style>
