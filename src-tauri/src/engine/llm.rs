//! Optional LLM re-ranker / completion suggester. Speaks the OpenAI chat completions API,
//! so it works with OpenAI, Anthropic-via-gateway, Ollama, vLLM, etc.

use std::time::Duration;

use async_trait::async_trait;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LlmConfig {
    pub base_url: String,
    pub api_key: String,
    pub model: String,
    /// Hard timeout for the LLM call (ms). After this the engine returns without it.
    pub timeout_ms: u64,
}

impl Default for LlmConfig {
    fn default() -> Self {
        Self {
            base_url: "https://api.openai.com/v1".into(),
            api_key: String::new(),
            model: "gpt-4o-mini".into(),
            timeout_ms: 250,
        }
    }
}

#[async_trait]
pub trait LlmReranker: Send + Sync {
    /// Given the user's prefix and a set of rule-based candidates, return a
    /// re-ordered, possibly-augmented list of suggestions.
    async fn rerank(
        &self,
        prefix: &str,
        context: Option<&str>,
        candidates: &[String],
    ) -> anyhow::Result<Vec<String>>;
}

#[derive(Debug, Deserialize)]
struct ChatResponse {
    choices: Vec<Choice>,
}

#[derive(Debug, Deserialize)]
struct Choice {
    message: ResponseMessage,
}

#[derive(Debug, Deserialize)]
struct ResponseMessage {
    content: String,
}

pub struct OpenAiReranker {
    config: LlmConfig,
    client: reqwest::Client,
}

impl OpenAiReranker {
    pub fn new(config: LlmConfig) -> Self {
        let client = reqwest::Client::builder()
            .timeout(Duration::from_millis(config.timeout_ms.max(100)))
            .build()
            .unwrap_or_default();
        Self { config, client }
    }
}

#[async_trait]
impl LlmReranker for OpenAiReranker {
    async fn rerank(
        &self,
        prefix: &str,
        context: Option<&str>,
        candidates: &[String],
    ) -> anyhow::Result<Vec<String>> {
        if self.config.api_key.is_empty() {
            return Ok(Vec::new());
        }
        let system = "You re-rank and expand input-method candidates. Given the user's partial input and a set of rule-based candidates, return the best 5 suggestions as a JSON array of strings, most relevant first. Output ONLY valid JSON.";
        let ctx = context.unwrap_or("");
        let user = format!(
            "Prefix: \"{}\"\nContext: \"{}\"\nRule candidates: {:?}\nReturn JSON array of 5 strings.",
            prefix, ctx, candidates
        );
        let body = serde_json::json!({
            "model": self.config.model,
            "messages": [
                { "role": "system", "content": system },
                { "role": "user", "content": user }
            ],
            "temperature": 0.2,
            "max_tokens": 120
        });
        let url = format!("{}/chat/completions", self.config.base_url.trim_end_matches('/'));
        let res = self
            .client
            .post(&url)
            .bearer_auth(&self.config.api_key)
            .json(&body)
            .send()
            .await?;
        let status = res.status();
        let text = res.text().await.unwrap_or_default();
        if !status.is_success() {
            anyhow::bail!("LLM error {}: {}", status, text);
        }
        let parsed: ChatResponse = serde_json::from_str(&text)?;
        let content = parsed
            .choices
            .into_iter()
            .next()
            .map(|c| c.message.content)
            .unwrap_or_default();
        // Try to parse the JSON array out of the content.
        let trimmed = content.trim();
        let start = trimmed.find('[');
        let end = trimmed.rfind(']');
        if let (Some(s), Some(e)) = (start, end) {
            // Guard s <= e: content like "] junk [" must not slice backwards.
            if s <= e {
                if let Ok(arr) = serde_json::from_str::<Vec<String>>(&trimmed[s..=e]) {
                    return Ok(arr);
                }
            }
        }
        Ok(Vec::new())
    }
}
