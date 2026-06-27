//! Pinyin index for Chinese entries.
//!
//! For each Chinese character we record:
//! - the **full pinyin** without tones (`ni`, `hao`)
//! - the **first letter** (`n`, `h`) for fast short queries.
//!
//! The index lets the IMK layer convert pinyin keystrokes ("ni") into
//! Chinese candidates ("你", "你好", …) without needing a system-level IME.
//!
//! Under the hood we delegate to the `pinyin` crate (mozillazg/rust-pinyin),
//! which ships Unicode-wide coverage of CJK Unified Ideographs through
//! extension G.  That means *any* Chinese word — not just a hard-coded demo
//! set — gets recognised by typing its pinyin.

use pinyin::ToPinyin;

/// Pinyin tokens for an entire string. Each contiguous run of known
/// Chinese characters becomes a single "word token" with concatenated
/// full pinyin (e.g. "你好" → "ni" + "hao") plus the joined first letters
/// (`nh`). Non-Chinese characters break the run.
#[derive(Debug, Default, Clone)]
pub struct PinyinTokens {
    /// Concatenated full pinyin of the entire input (lower-case ASCII).
    pub full: String,
    /// Concatenated first letters (lower-case ASCII).
    pub first: String,
}

/// Tokenize a string into concatenated full pinyin + concatenated first
/// letters, skipping non-Chinese / unknown characters silently.
pub fn tokenize(input: &str) -> PinyinTokens {
    let mut out = PinyinTokens::default();
    for ch in input.chars() {
        if let Some(p) = ch.to_pinyin() {
            out.full.push_str(p.plain());
            if let Some(c) = p.plain().chars().next() {
                out.first.push(c);
            }
        }
    }
    out
}

/// Score how well `query` (lower-case a-z) matches the pinyin of `text`.
/// Returns `Some(score)` where higher is better, or `None` if no match.
///
/// Matching rules (in order of preference):
/// 1. Full pinyin starts with query exactly (e.g. "ni" matches "你好").
/// 2. First-letter string starts with query (e.g. "nh" matches "你好").
pub fn score(query: &str, text: &str) -> Option<f32> {
    if query.is_empty() || !query.chars().all(|c| c.is_ascii_lowercase()) {
        return None;
    }
    let tokens = tokenize(text);
    if tokens.full.is_empty() {
        return None;
    }

    if let Some(rest) = tokens.full.strip_prefix(query) {
        // Exact full-pinyin prefix — strongest signal.
        // Slightly favor shorter remainder (closer complete match).
        let len_bonus = 1.0 / (1.0 + rest.len() as f32 * 0.05);
        return Some(0.9 * len_bonus);
    }

    if tokens.first.starts_with(query) {
        let rest = tokens.first.len() - query.len();
        return Some(0.7 / (1.0 + rest as f32 * 0.1));
    }

    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tokenize_basic() {
        let t = tokenize("你好");
        assert_eq!(t.full, "nihao");
        assert_eq!(t.first, "nh");
    }

    #[test]
    fn score_full_prefix() {
        assert!(score("ni", "你好").unwrap() > score("nij", "你好").unwrap_or(0.0));
        assert!(score("ni", "你").is_some());
        assert!(score("nihao", "你好").is_some());
        assert!(score("hao", "好").is_some());
    }

    #[test]
    fn score_first_letter() {
        assert!(score("nh", "你好").is_some());
        assert!(score("zt", "昨天").is_some());
    }

    #[test]
    fn score_rejects_non_ascii() {
        assert!(score("你", "你好").is_none());
        assert!(score("ni!", "你好").is_none());
    }

    #[test]
    fn score_no_match() {
        assert!(score("xyz", "你好").is_none());
    }

    #[test]
    fn unicode_wide_coverage() {
        assert!(score("beijing", "北京").is_some());
        assert!(score("shanghai", "上海").is_some());
        assert!(score("zhongguo", "中国").is_some());
        assert!(score("pg", "苹果").is_some()); // ping+guo first letters
    }
}
