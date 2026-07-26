//! Completion engine: in-memory Trie + frequency tables with optional LLM re-ranker.

mod frequency;
mod llm;
mod trie;

pub use frequency::FrequencyTable;
pub use llm::{LlmConfig, LlmReranker, OpenAiReranker};
pub use trie::Trie;

use serde::{Deserialize, Serialize};
use unicode_segmentation::UnicodeSegmentation;

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Language {
    Zh,
    En,
    Code,
    Mixed,
}

impl Language {
    pub fn from_str(s: &str) -> Self {
        match s {
            "zh" => Self::Zh,
            "en" => Self::En,
            "code" => Self::Code,
            _ => Self::Mixed,
        }
    }
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum CandidateSource {
    /// Pulled from the in-memory trie (rule-based prefix match).
    Rule,
    /// Pulled from the long-term memory (learned entry).
    Learned,
    /// Suggested by the LLM re-ranker.
    Llm,
    /// Imported from a user-supplied dictionary.
    Manual,
    /// Matched via pinyin → Chinese lookup.
    Pinyin,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Candidate {
    pub text: String,
    pub source: CandidateSource,
    pub score: f32,
    pub frequency: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub consumed: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CompletionRequest {
    pub prefix: String,
    pub context: Option<String>,
    pub max_candidates: usize,
}

pub struct CompletionEngine {
    pub trie: Trie,
    pub frequency: FrequencyTable,
    pub llm: Option<std::sync::Arc<dyn LlmReranker>>,
    pub llm_config: Option<LlmConfig>,
}

impl Default for CompletionEngine {
    fn default() -> Self {
        Self::new()
    }
}

impl CompletionEngine {
    pub fn new() -> Self {
        Self {
            trie: Trie::new(),
            frequency: FrequencyTable::new(),
            llm: None,
            llm_config: None,
        }
    }

    /// Install (or hot-swap) the LLM re-ranker from a config.
    /// An empty API key disables the re-ranker.
    pub fn set_llm(&mut self, config: LlmConfig) {
        if config.api_key.is_empty() {
            self.llm = None;
            self.llm_config = Some(config);
        } else {
            self.llm = Some(std::sync::Arc::new(OpenAiReranker::new(config.clone())));
            self.llm_config = Some(config);
        }
    }

    /// Cheap clone of the active re-ranker + its timeout so callers can
    /// release the engine lock before performing the (slow) network call.
    pub fn llm_ctx(&self) -> Option<(std::sync::Arc<dyn LlmReranker>, u64)> {
        let reranker = self.llm.clone()?;
        let timeout = self
            .llm_config
            .as_ref()
            .map(|c| c.timeout_ms)
            .unwrap_or(250);
        Some((reranker, timeout))
    }

    pub fn insert(&mut self, content: &str, frequency: u32, language: String) {
        self.trie.insert(content);
        self.frequency
            .increment(content, language, frequency);
    }

    /// Remove a word from the in-memory structures (mirror of a DB forget).
    pub fn remove(&mut self, content: &str) {
        self.trie.remove(content);
        self.frequency.remove(content);
    }

    /// Detect the dominant script of the given input.
    pub fn detect_language(input: &str) -> Language {
        if input.is_empty() {
            return Language::Mixed;
        }
        let mut has_zh = false;
        let mut has_en = false;
        let mut has_code = false;
        for ch in input.chars() {
            if ('\u{4E00}'..='\u{9FFF}').contains(&ch) {
                has_zh = true;
            } else if ch.is_ascii_alphabetic() {
                has_en = true;
            } else if ch.is_ascii_digit() || matches!(ch, '_' | '(' | ')' | '{' | '}' | '<' | '>' | '=' | ';' | '.') {
                has_code = true;
            }
        }
        match (has_zh, has_en || has_code) {
            (true, false) => Language::Zh,
            (false, true) if has_code => Language::Code,
            (false, true) => Language::En,
            _ => Language::Mixed,
        }
    }

    /// Lower the prefix to the nearest "word boundary" so we can search the Trie.
    ///
    /// For Chinese we use the last few graphemes; for English/code we use the
    /// last token.
    pub fn extract_query<'a>(&self, input: &'a str) -> &'a str {
        if input.is_empty() {
            return "";
        }
        let lang = Self::detect_language(input);
        match lang {
            Language::Zh | Language::Mixed => {
                // For mixed content like "你好 zenmoban", pinyin tails should be
                // extracted as whole words, not split into individual graphemes.
                // First try word-boundary extraction (same as English path).
                let bytes = input.as_bytes();
                let mut start = input.len();
                for (i, b) in bytes.iter().enumerate().rev() {
                    if b.is_ascii_whitespace() || matches!(b, b'(' | b')' | b',' | b';' | b'\n' | b'\t') {
                        start = i + 1;
                        break;
                    }
                    if i == 0 {
                        start = 0;
                    }
                }
                let word_tail = &input[start..];
                if !word_tail.is_empty() && word_tail.chars().all(|c| c.is_ascii_lowercase()) {
                    return word_tail;
                }

                // Otherwise, use grapheme-based extraction for Chinese: take
                // the last few graphemes but never cross a whitespace or
                // punctuation boundary — already-committed words separated by
                // a space must not leak into the query.
                let graphemes: Vec<&str> = input.graphemes(true).collect();
                if graphemes.is_empty() {
                    return "";
                }
                let mut suffix_len = 0usize;
                let mut taken = 0usize;
                for g in graphemes.iter().rev() {
                    let is_boundary = g.chars().all(|c| {
                        c.is_whitespace() || (c.is_ascii() && !c.is_ascii_alphanumeric())
                    });
                    if is_boundary || taken == 4 {
                        break;
                    }
                    suffix_len += g.len();
                    taken += 1;
                }
                &input[input.len() - suffix_len..]
            }
            Language::En | Language::Code => {
                // Find the last whitespace/punctuation break.
                let bytes = input.as_bytes();
                let mut start = input.len();
                for (i, b) in bytes.iter().enumerate().rev() {
                    if b.is_ascii_whitespace() || matches!(b, b'(' | b')' | b',' | b';' | b'\n' | b'\t') {
                        start = i + 1;
                        break;
                    }
                    if i == 0 {
                        start = 0;
                    }
                }
                &input[start..]
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_chinese() {
        assert_eq!(CompletionEngine::detect_language("你好"), Language::Zh);
    }

    #[test]
    fn detects_english() {
        assert_eq!(CompletionEngine::detect_language("hello world"), Language::En);
    }

    #[test]
    fn detects_code() {
        assert_eq!(CompletionEngine::detect_language("fn main()"), Language::Code);
    }

    #[test]
    fn extracts_chinese_query() {
        let engine = CompletionEngine::new();
        assert_eq!(engine.extract_query("你好世"), "你好世");
    }

    #[test]
    fn extracts_pinyin_tail_from_mixed() {
        let engine = CompletionEngine::new();
        // Pinyin tails in mixed content must stay whole
        assert_eq!(engine.extract_query("你好 zenmoban"), "zenmoban");
        assert_eq!(engine.extract_query("你好 zen"), "zen");
        assert_eq!(engine.extract_query("世界 nihao"), "nihao");
    }

    #[test]
    fn extracts_english_query() {
        let engine = CompletionEngine::new();
        assert_eq!(engine.extract_query("hello wor"), "wor");
    }
}
