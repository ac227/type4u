<script lang="ts">
  import { onMount } from "svelte";
  import { api } from "./api";
  import { status } from "./stores";
  import type { LlmConfig } from "./types";

  let config = $state<LlmConfig>({
    base_url: "https://api.openai.com/v1",
    api_key: "",
    model: "gpt-4o-mini",
    timeout_ms: 3000,
  });

  let saved = $state(false);
  let testing = $state(false);

  onMount(async () => {
    try {
      const stored = await api.getLlmConfig();
      if (stored) config = stored;
    } catch {
      // 没有已保存的配置时保持默认值。
    }
  });

  async function handleSave() {
    try {
      await api.setLlmConfig(config);
      saved = true;
      status.set(
        config.api_key
          ? "LLM 配置已保存，重排已启用"
          : "LLM 配置已保存（API Key 为空，重排未启用）"
      );
      setTimeout(() => { saved = false; }, 2000);
    } catch (e) {
      status.set(`保存失败: ${(e as Error).message}`);
    }
  }

  async function handleTest() {
    testing = true;
    status.set("正在测试 LLM 连接…");
    try {
      const suggestions = await api.testLlmConfig(config);
      status.set(
        suggestions.length > 0
          ? `LLM 连接成功，返回示例候选: ${suggestions.slice(0, 3).join("、")}`
          : "LLM 连接成功（未返回候选，请检查模型名）"
      );
    } catch (e) {
      const msg = typeof e === "string" ? e : (e as Error).message;
      status.set(`LLM 连接失败: ${msg}`);
    } finally {
      testing = false;
    }
  }
</script>

<section class="llm-panel">
  <header>
    <h3>AI 补全配置</h3>
    <span class="badge badge-llm">可选</span>
  </header>

  <p class="desc">
    配置 OpenAI 或兼容 API（Claude、硅基流动等），启用 AI 增强候选词排序。
    不填写则仅使用规则引擎和记忆。
  </p>

  <div class="field">
    <label for="llm-base">API 地址</label>
    <input
      id="llm-base"
      type="url"
      bind:value={config.base_url}
      placeholder="https://api.openai.com/v1"
    />
  </div>

  <div class="field">
    <label for="llm-key">API Key</label>
    <input
      id="llm-key"
      type="password"
      bind:value={config.api_key}
      placeholder="sk-…"
    />
  </div>

  <div class="field-row">
    <div class="field">
      <label for="llm-model">模型</label>
      <input
        id="llm-model"
        type="text"
        bind:value={config.model}
        placeholder="gpt-4o-mini"
      />
    </div>
    <div class="field">
      <label for="llm-timeout">超时 (ms)</label>
      <input
        id="llm-timeout"
        type="number"
        bind:value={config.timeout_ms}
        min="500"
        max="30000"
      />
    </div>
  </div>

  <div class="actions">
    <button onclick={handleTest} disabled={testing}>
      {testing ? "测试中…" : "测试连接"}
    </button>
    <button class="primary" onclick={handleSave}>
      {saved ? "已保存 ✓" : "保存配置"}
    </button>
  </div>
</section>

<style>
  .llm-panel {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }

  header {
    display: flex;
    align-items: center;
    gap: 10px;
  }

  h3 {
    font-size: 12px;
    text-transform: uppercase;
    letter-spacing: 0.05em;
    color: var(--text2);
    margin: 0;
  }

  .desc {
    font-size: 12px;
    color: var(--text2);
    line-height: 1.5;
    margin: 0;
    padding: 8px 10px;
    background: var(--surface2);
    border-radius: 6px;
    border-left: 3px solid var(--accent);
  }

  .field {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }

  .field-row {
    display: grid;
    grid-template-columns: 2fr 1fr;
    gap: 10px;
  }

  label {
    font-size: 12px;
    color: var(--text2);
    font-weight: 500;
  }

  input {
    padding: 8px 10px;
    background: var(--surface2);
    border: 1px solid var(--border);
    border-radius: 6px;
    color: var(--text);
    font-size: 13px;
    font-family: var(--mono);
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

  .actions {
    display: flex;
    gap: 8px;
    justify-content: flex-end;
  }
</style>
