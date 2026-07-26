<script lang="ts">
  import { candidates, selectedIndex } from "./stores";
  import { sourceClass, sourceLabel, type Candidate } from "./types";

  // 点击候选词时的上屏回调，由 App 传入。
  // 键盘导航（↑↓/数字键/Enter）由编辑器的 keydown 处理，
  // 不在 window 上挂全局监听——否则会劫持其他输入框的方向键。
  let { onaccept }: { onaccept?: (cand: Candidate) => void } = $props();

  function acceptItem(idx: number) {
    selectedIndex.set(idx);
    const cand = $candidates[idx];
    if (cand) onaccept?.(cand);
  }
</script>

{#if $candidates.length > 0}
  <div class="overlay" role="listbox" aria-label="候选词">
    <div class="overlay-header">
      <span class="title">候选</span>
      <span class="hint">↑↓ 选择 · 数字/Enter/点击 上屏 · Esc 关闭</span>
    </div>
    <ul>
      {#each $candidates as cand, idx (cand.text + idx)}
        <li
          class="row"
          class:selected={idx === $selectedIndex}
          onclick={() => acceptItem(idx)}
          onmouseenter={() => selectedIndex.set(idx)}
          onkeydown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); acceptItem(idx); } }}
          role="option"
          tabindex="0"
          aria-selected={idx === $selectedIndex}
        >
          <span class="index">{idx + 1}</span>
          <span class="text">{cand.text}</span>
          <span class="meta">
            <span class={sourceClass(cand.source)}>{sourceLabel(cand.source)}</span>
            {#if cand.frequency > 1}
              <span class="freq-tag">×{cand.frequency}</span>
            {/if}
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
