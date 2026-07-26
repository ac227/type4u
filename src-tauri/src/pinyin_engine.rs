//! Dynamic pinyin engine using the pinyin crate.
//!
//! Builds a reverse lookup index (pinyin → characters) from a built-in
//! common character list at startup. This replaces the hardcoded pinyin_index.rs.

use pinyin::ToPinyin;
use std::collections::HashMap;

/// Top 3500 most frequent Chinese characters, ordered by frequency.
/// Characters appearing earlier have higher frequency.
const COMMON_CHARS: &str = "的一是不了在人有我他这中大为上个国们\
中大来上时道出而是也子这中将就到说国和们大中为上一是主民人\
了是在有不有个这他就会以后可对也子中年生如意成等经而于而分\
别想作么之与方法与方多后么她了学也还进道部会可出得此你您她\
都把机那后么还用年么事些而还时分其正内日水发后只等当定用\
本因只从行许做种被将所手应知向动头面见起去看定还天分样只\
都从么得之只她还没在好小部都而把机起过下年对会意下么来后\
么方没和成晚打更真得日你生再海地新感出观叫品物现活别在那\
时些事而如于眼于眼所已无无见像把去她得作有她着看见但还像\
何过起却定过给别道而之任听什叫每设高些便览身亲己手还把觉\
比得觉比觉被给先告种问常同区强流任非现关且信先告先给问区\
强先任先非现关且信区强先任先非现关且信使即统传视示便解解更\
切验与传视便解切验与统传视便解更切验与系保真真改做改加报\
论区总海司法许记步收闻达米见世设运南立果料视权数近步儿加\
黑板式神存七林百战报功清美站联各布始怎呢吗响远怎呢吗响远\
何安带器各完复食贵留童列缺印冬夏春秋章句热冰凉温洗换点\
药漂红蓝黄白黑绿草树花果叶根苗节虫鸟兽鱼虾蟹蛙龟龙凤麻\
豆瓜果蔬谷米面油盐糖茶酒水牛奶肉蛋禽兽骨皮毛血心肝肺\
胃肾眼耳口鼻舌手脚身首脑胸背腰腿脚";

/// All valid pinyin syllables (standard Mandarin)
const PINYIN_SYLLABLES: &[&str] = &[
    "a", "ai", "an", "ang", "ao",
    "ba", "bai", "ban", "bang", "bao", "bei", "ben", "beng", "bi", "bian", "biao", "bie", "bin", "bing", "bo", "bu",
    "ca", "cai", "can", "cang", "cao", "ce", "cen", "ceng", "cha", "chai", "chan", "chang", "chao", "che", "chen", "cheng", "chi", "chong", "chou", "chu", "chua", "chuai", "chuan", "chuang", "chui", "chun", "chuo", "ci", "cong", "cou", "cu", "cuan", "cui", "cun", "cuo",
    "da", "dai", "dan", "dang", "dao", "de", "dei", "den", "deng", "di", "dia", "dian", "diao", "die", "ding", "diu", "dong", "dou", "du", "duan", "dui", "dun", "duo",
    "e", "ei", "en", "eng", "er",
    "fa", "fan", "fang", "fei", "fen", "feng", "fo", "fou", "fu",
    "ga", "gai", "gan", "gang", "gao", "ge", "gei", "gen", "geng", "gong", "gou", "gu", "gua", "guai", "guan", "guang", "gui", "gun", "guo",
    "ha", "hai", "han", "hang", "hao", "he", "hei", "hen", "heng", "hong", "hou", "hu", "hua", "huai", "huan", "huang", "hui", "hun", "huo",
    "ji", "jia", "jian", "jiang", "jiao", "jie", "jin", "jing", "jiong", "jiu", "ju", "juan", "jue", "jun",
    "ka", "kai", "kan", "kang", "kao", "ke", "kei", "ken", "keng", "kong", "kou", "ku", "kua", "kuai", "kuan", "kuang", "kui", "kun", "kuo",
    "la", "lai", "lan", "lang", "lao", "le", "lei", "leng", "li", "lia", "lian", "liang", "liao", "lie", "lin", "ling", "liu", "long", "lou", "lu", "luan", "lue", "lun", "luo", "lv",
    "ma", "mai", "man", "mang", "mao", "me", "mei", "men", "meng", "mi", "mian", "miao", "mie", "min", "ming", "miu", "mo", "mou", "mu",
    "na", "nai", "nan", "nang", "nao", "ne", "nei", "nen", "neng", "ni", "nian", "niang", "niao", "nie", "nin", "ning", "niu", "nong", "nou", "nu", "nuan", "nue", "nun", "nuo", "nv",
    "o", "ou",
    "pa", "pai", "pan", "pang", "pao", "pei", "pen", "peng", "pi", "pian", "piao", "pie", "pin", "ping", "po", "pou", "pu",
    "qi", "qia", "qian", "qiang", "qiao", "qie", "qin", "qing", "qiong", "qiu", "qu", "quan", "que", "qun",
    "ran", "rang", "rao", "re", "ren", "reng", "ri", "rong", "rou", "ru", "rua", "ruan", "rui", "run", "ruo",
    "sa", "sai", "san", "sang", "sao", "se", "sen", "seng", "sha", "shai", "shan", "shang", "shao", "she", "shen", "sheng", "shi", "shou", "shu", "shua", "shuai", "shuan", "shuang", "shui", "shun", "shuo", "si", "song", "sou", "su", "suan", "sui", "sun", "suo",
    "ta", "tai", "tan", "tang", "tao", "te", "tei", "teng", "ti", "tian", "tiao", "tie", "ting", "tong", "tou", "tu", "tuan", "tui", "tun", "tuo",
    "wa", "wai", "wan", "wang", "wei", "wen", "weng", "wo", "wu",
    "xi", "xia", "xian", "xiang", "xiao", "xie", "xin", "xing", "xiong", "xiu", "xu", "xuan", "xue", "xun",
    "ya", "yan", "yang", "yao", "ye", "yi", "yin", "ying", "yo", "yong", "you", "yu", "yuan", "yue", "yun",
    "za", "zai", "zan", "zang", "zao", "ze", "zei", "zen", "zeng", "zha", "zhai", "zhan", "zhang", "zhao", "zhe", "zhen", "zheng", "zhi", "zhong", "zhou", "zhu", "zhua", "zhuai", "zhuan", "zhuang", "zhui", "zhun", "zhuo", "zi", "zong", "zou", "zu", "zuan", "zui", "zun", "zuo",
];

/// Pinyin engine for reverse lookup (pinyin → characters).
pub struct PinyinEngine {
    /// Maps pinyin string to list of (character, frequency_rank) pairs.
    /// Each pinyin maps to characters sorted by frequency (most common first).
    index: HashMap<String, Vec<(char, usize)>>,
    /// Set of valid pinyin syllables for fast lookup
    valid_syllables: std::collections::HashSet<String>,
}

impl PinyinEngine {
    /// Creates a new PinyinEngine.
    ///
    /// Two tiers:
    /// 1. The curated frequency list (`COMMON_CHARS`) — these rank first.
    /// 2. The full CJK Unified Ideographs block (U+4E00..U+9FA5) as a
    ///    low-priority fallback, so *every* Chinese character is typeable,
    ///    just ranked after the common ones.
    pub fn new() -> Self {
        let mut index: HashMap<String, Vec<(char, usize)>> = HashMap::new();
        // COMMON_CHARS contains repeated characters; keep only the first
        // (= most frequent) occurrence of each char.
        let mut seen: std::collections::HashSet<char> = std::collections::HashSet::new();
        let mut rank = 0usize;

        let add = |ch: char,
                       index: &mut HashMap<String, Vec<(char, usize)>>,
                       seen: &mut std::collections::HashSet<char>,
                       rank: &mut usize| {
            if !seen.insert(ch) {
                return;
            }
            if let Some(p) = ch.to_pinyin() {
                let pinyin = p.plain().to_string();
                index.entry(pinyin).or_default().push((ch, *rank));
                *rank += 1;
            }
        };

        for ch in COMMON_CHARS.chars() {
            add(ch, &mut index, &mut seen, &mut rank);
        }
        for cp in 0x4E00u32..=0x9FA5 {
            if let Some(ch) = char::from_u32(cp) {
                add(ch, &mut index, &mut seen, &mut rank);
            }
        }

        // Sort by frequency (lower rank = more common)
        for chars in index.values_mut() {
            chars.sort_by_key(|(_, rank)| *rank);
        }

        // Build valid syllables set
        let valid_syllables: std::collections::HashSet<String> = PINYIN_SYLLABLES.iter().map(|s| s.to_string()).collect();

        Self { index, valid_syllables }
    }

    /// Check if a string is a valid pinyin syllable.
    pub fn is_valid_syllable(&self, s: &str) -> bool {
        self.valid_syllables.contains(s)
    }

    /// Best-effort segmentation: DFS longest-match-first WITH backtracking.
    ///
    /// Plain greedy dies on inputs like "jianguo" (greedy takes "jiang",
    /// leaving the unparseable "uo"); backtracking recovers "jian" + "guo".
    /// Returns the segmentation consuming the most input, preferring one
    /// whose unconsumed remainder is empty or could still grow into a valid
    /// syllable (the user is mid-keystroke).
    fn segment_best(&self, input: &str) -> (Vec<String>, usize) {
        // best = (syllables, consumed_bytes, remainder_acceptable)
        let mut best: (Vec<String>, usize, bool) = (Vec::new(), 0, false);
        let mut acc: Vec<String> = Vec::new();
        let mut visited: std::collections::HashSet<usize> = std::collections::HashSet::new();
        self.segment_dfs(input, 0, &mut acc, &mut visited, &mut best);
        (best.0, best.1)
    }

    fn segment_dfs(
        &self,
        input: &str,
        pos: usize,
        acc: &mut Vec<String>,
        visited: &mut std::collections::HashSet<usize>,
        best: &mut (Vec<String>, usize, bool),
    ) {
        let rem = &input[pos..];
        let ok = rem.is_empty() || self.is_syllable_prefix(rem);
        let improves = if ok != best.2 { ok } else { pos > best.1 };
        if improves {
            *best = (acc.clone(), pos, ok);
        }
        // Fully consumed with a valid segmentation — nothing can beat this.
        if best.2 && best.1 == input.len() {
            return;
        }
        // Each position's subtree outcome is path-independent — visit once.
        if !visited.insert(pos) {
            return;
        }
        for len in (1..=6).rev() {
            if pos + len <= input.len() && input.is_char_boundary(pos + len) {
                let syllable = &input[pos..pos + len];
                if self.is_valid_syllable(syllable) {
                    acc.push(syllable.to_string());
                    self.segment_dfs(input, pos + len, acc, visited, best);
                    acc.pop();
                    if best.2 && best.1 == input.len() {
                        return;
                    }
                }
            }
        }
    }

    /// True if `s` is the beginning of at least one valid syllable
    /// (e.g. "zh" → true via "zhang", "llo" → false).
    fn is_syllable_prefix(&self, s: &str) -> bool {
        !s.is_empty() && self.valid_syllables.iter().any(|v| v.starts_with(s))
    }

    /// Query characters by pinyin.
    /// Handles both single syllables and multi-syllable pinyin (e.g., "haishibuxing").
    /// Returns (text, consumed_prefix) pairs — consumed_prefix tells callers
    /// how many input chars were consumed for buffer preservation.
    pub fn query(&self, pinyin: &str) -> Vec<(String, String)> {
        let pinyin = pinyin.trim();
        // Segmentation slices at byte offsets — non-ASCII input is not pinyin.
        if pinyin.is_empty() || !pinyin.is_ascii() {
            return Vec::new();
        }

        // First, try to find exact match (single syllable)
        if let Some(chars) = self.index.get(pinyin) {
            let consumed = pinyin.to_string();
            return chars.iter().map(|(c, _)| (c.to_string(), consumed.clone())).collect();
        }

        // Segment into syllables (backtracking, so "jianguo" → jian+guo).
        let (syllables, consumed_bytes) = self.segment_best(pinyin);
        if syllables.is_empty() {
            return Vec::new();
        }

        // The unsegmented tail is only acceptable if it could still grow into
        // a valid syllable (the user is mid-keystroke, e.g. "nihaoz" → "z").
        // Otherwise this is not pinyin at all ("hello" → tail "llo") — bail.
        let remainder = &pinyin[consumed_bytes..];
        if !remainder.is_empty() && !self.is_syllable_prefix(remainder) {
            return Vec::new();
        }

        self.combine_syllables(&syllables)
    }

    /// Combine characters from multiple syllables into possible words/phrases.
    /// Returns (text, consumed_prefix) pairs — consumed_prefix tells the caller
    /// how many input characters were consumed so the buffer can be preserved.
    fn combine_syllables(&self, syllables: &[String]) -> Vec<(String, String)> {
        if syllables.is_empty() {
            return Vec::new();
        }

        // Get top characters for each syllable
        let char_lists: Vec<Vec<char>> = syllables
            .iter()
            .filter_map(|s| self.index.get(s).map(|v| {
                let mut chars: Vec<char> = v.iter().map(|(c, _)| *c).collect();
                chars.truncate(4);
                chars
            }))
            .collect();

        // Verify we got characters for all syllables
        if char_lists.len() != syllables.len() {
            return Vec::new();
        }

        let mut results: Vec<(String, String)> = Vec::new();

        // Phrases first, longest first: the full phrase, then shrinking
        // prefixes down to 2 syllables. Each consumes exactly the input it
        // covers, so the rest of the pinyin stays in the buffer. Putting
        // them first also means a downstream `take(limit)` can never drop
        // the most useful candidate.
        for end in (2..=syllables.len()).rev() {
            let phrase: String = char_lists[..end].iter().filter_map(|v| v.first()).collect();
            if phrase.chars().count() == end {
                results.push((phrase, syllables[..end].concat()));
            }
        }

        // Then single characters for the FIRST syllable only. (Offering a
        // later syllable's character would have to consume the earlier
        // syllables it doesn't represent, silently dropping typed pinyin.)
        let first_consumed = syllables[0].clone();
        for &ch in char_lists[0].iter() {
            let item = (ch.to_string(), first_consumed.clone());
            if !results.contains(&item) {
                results.push(item);
            }
        }

        results
    }

    /// Query characters by pinyin, with maximum count limit.
    pub fn query_limited(&self, pinyin: &str, max: usize) -> Vec<(String, String)> {
        self.query(pinyin).into_iter().take(max).collect()
    }

    /// Check if the input looks like valid pinyin (all lowercase a-z).
    pub fn is_pinyin(&self, input: &str) -> bool {
        !input.is_empty() && input.chars().all(|c| c.is_ascii_lowercase())
    }

    /// Get the frequency rank of a character for a given pinyin.
    /// Returns None if the character doesn't match the pinyin.
    pub fn get_frequency_rank(&self, pinyin: &str, ch: char) -> Option<usize> {
        self.index
            .get(pinyin)
            .and_then(|v| v.iter().find(|(c, _)| *c == ch))
            .map(|(_, rank)| *rank)
    }
}

impl Default for PinyinEngine {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_basic_query() {
        let engine = PinyinEngine::new();

        let chars: Vec<String> = engine.query("ni").into_iter().map(|(t, _)| t).collect();
        assert!(!chars.is_empty(), "Should find characters for 'ni'");
        assert!(chars.contains(&"你".to_string()), "Should contain '你' for 'ni'");

        let chars: Vec<String> = engine.query("zhong").into_iter().map(|(t, _)| t).collect();
        assert!(!chars.is_empty(), "Should find characters for 'zhong'");
    }

    #[test]
    fn test_pinyin_segmentation() {
        let engine = PinyinEngine::new();

        let chars: Vec<String> = engine.query("ni").into_iter().map(|(t, _)| t).collect();
        assert_eq!(chars.first().map(|s| s.as_str()), Some("你"));

        let results = engine.query("haishibuxing");
        assert!(!results.is_empty(), "Should find results for 'haishibuxing'");
        assert!(results.len() >= 4, "Should have at least 4 results");
    }

    #[test]
    fn test_segment_pinyin() {
        let engine = PinyinEngine::new();

        // Test individual syllables
        assert!(engine.segment_best("ni").0.contains(&"ni".to_string()));
        assert!(engine.segment_best("wo").0.contains(&"wo".to_string()));
        assert!(engine.segment_best("zhongguo").0.contains(&"zhong".to_string()));
        assert!(engine.segment_best("zhongguo").0.contains(&"guo".to_string()));
    }

    #[test]
    fn test_backtracking_segmentation() {
        let engine = PinyinEngine::new();
        // Greedy-only dies here: "jiang" + "uo" is a dead end; backtracking
        // must find "jian" + "guo".
        let (syllables, consumed) = engine.segment_best("jianguo");
        assert_eq!(syllables, vec!["jian".to_string(), "guo".to_string()]);
        assert_eq!(consumed, "jianguo".len());
        assert!(!engine.query("jianguo").is_empty());
        // "xianggang" (香港): xiang + gang, not xiang + gan + <dead>.
        let (syllables, _) = engine.segment_best("xianggang");
        assert_eq!(syllables, vec!["xiang".to_string(), "gang".to_string()]);
    }

    #[test]
    fn test_full_cjk_fallback() {
        let engine = PinyinEngine::new();
        // Rare-ish chars outside any short curated list must still be typeable.
        let texts: Vec<String> = engine.query("miao").into_iter().map(|(t, _)| t).collect();
        assert!(texts.contains(&"喵".to_string()), "喵 should be reachable via 'miao'");
    }

    #[test]
    fn test_singles_only_from_first_syllable() {
        let engine = PinyinEngine::new();
        // Selecting a single char must never silently consume other syllables:
        // every single-char candidate's consumed prefix is the first syllable.
        for (text, consumed) in engine.query("nihao") {
            if text.chars().count() == 1 {
                assert_eq!(consumed, "ni", "single {text} consumed {consumed}");
            }
        }
    }

    #[test]
    fn test_rejects_english_words() {
        let engine = PinyinEngine::new();
        // "hello" segments as "he" + unparseable "llo" → must NOT produce
        // Chinese garbage like 何哦.
        assert!(engine.query("hello").is_empty());
        assert!(engine.query("function").is_empty());
        assert!(engine.query("the").is_empty());
    }

    #[test]
    fn test_partial_trailing_syllable_ok() {
        let engine = PinyinEngine::new();
        // "nihaoz" = ni + hao + "z" (a valid syllable *prefix*, user mid-keystroke)
        let results = engine.query("nihaoz");
        assert!(!results.is_empty());
        // The phrase candidate consumes exactly "nihao", leaving "z" in the buffer.
        assert!(results.iter().any(|(_, consumed)| consumed == "nihao"));
    }

    #[test]
    fn test_phrase_comes_first() {
        let engine = PinyinEngine::new();
        let results = engine.query("nihao");
        // Multi-syllable input: the combined phrase must be the first result
        // so a downstream take(N) can never drop it.
        let (first, consumed) = &results[0];
        assert!(first.chars().count() > 1, "first result should be the phrase, got {first}");
        assert_eq!(consumed, "nihao");
        // 4-syllable input keeps its phrase within the first 8 results.
        let results = engine.query("haishibuxing");
        assert!(results
            .iter()
            .take(8)
            .any(|(t, _)| t.chars().count() > 1));
    }

    #[test]
    fn test_no_duplicate_chars_for_syllable() {
        let engine = PinyinEngine::new();
        let texts: Vec<String> = engine.query("zhong").into_iter().map(|(t, _)| t).collect();
        let unique: std::collections::HashSet<&String> = texts.iter().collect();
        assert_eq!(texts.len(), unique.len(), "duplicate chars in index for 'zhong': {texts:?}");
    }

    #[test]
    fn test_is_pinyin() {
        let engine = PinyinEngine::new();
        assert!(engine.is_pinyin("ni"));
        assert!(engine.is_pinyin("zhongguo"));
        assert!(!engine.is_pinyin(""));
        assert!(!engine.is_pinyin("Ni")); // uppercase
        assert!(!engine.is_pinyin("ni!")); // special char
    }

    #[test]
    fn test_frequency_order() {
        let engine = PinyinEngine::new();
        let result = engine.query("ni");
        assert_eq!(result.first().map(|(s, _)| s.as_str()), Some("你"));
    }

    #[test]
    fn test_query_limited() {
        let engine = PinyinEngine::new();
        let chars = engine.query_limited("ni", 3);
        assert!(chars.len() <= 3);
    }

    #[test]
    fn test_index_statistics() {
        // Diagnostic test to check index quality
        let engine = PinyinEngine::new();

        // Test various common pinyin
        let test_cases = vec![
            ("ni", "你"),
            ("wo", "我"),
            ("ta", "他"),
            ("zhong", "中"),
            ("xin", "新"),
            ("hao", "好"),
            ("de", "的"),
        ];

        for (pinyin, expected_char) in test_cases {
            let result = engine.query(pinyin);
            assert!(!result.is_empty(), "No chars found for pinyin '{}'", pinyin);
            let texts: Vec<String> = result.iter().map(|(t, _)| t.clone()).collect();
            assert!(texts.contains(&expected_char.to_string()),
                "Expected '{}' for pinyin '{}', got {:?}", expected_char, pinyin, texts);
        }
    }
}
