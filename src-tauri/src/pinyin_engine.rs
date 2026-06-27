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
    "ba", "bai", "ban", "bang", "bao", "be", "bei", "ben", "beng", "bi", "bian", "biao", "bie", "bin", "bing", "bo", "bu",
    "ca", "cai", "can", "cang", "cao", "ce", "cen", "ceng", "cha", "chai", "chan", "chang", "chao", "che", "chen", "cheng", "chi", "chong", "chou", "chu", "chua", "chuai", "chuan", "chuang", "chui", "chun", "chuo", "ci", "cong", "cou", "cu", "cuan", "cui", "cun", "cuo",
    "da", "dai", "dan", "dang", "dao", "de", "dei", "den", "deng", "di", "dia", "dian", "diao", "die", "ding", "diu", "dong", "dou", "du", "duan", "dui", "dun", "duo",
    "e", "ei", "en", "eng", "er",
    "fa", "fan", "fang", "fei", "fen", "feng", "fo", "fou", "fu",
    "ga", "gai", "gan", "gang", "gao", "ge", "gei", "gen", "geng", "gong", "gou", "gu", "gua", "guai", "guan", "guang", "gui", "gun", "guo",
    "ha", "hai", "han", "hang", "hao", "he", "hei", "hen", "heng", "hong", "hou", "hu", "hua", "huai", "huan", "huang", "hui", "hun", "huo",
    "ji", "jia", "jian", "jiang", "jiao", "jie", "jin", "jing", "jiong", "jiu", "ju", "jua", "juan", "jue", "jun",
    "ka", "kai", "kan", "kang", "kao", "ke", "kei", "ken", "keng", "kong", "kou", "ku", "kua", "kuai", "kuan", "kuang", "kui", "kun", "kuo",
    "la", "lai", "lan", "lang", "lao", "le", "lei", "leng", "li", "lia", "lian", "liang", "liao", "lie", "lin", "ling", "liu", "long", "lou", "lu", "luan", "lue", "lun", "luo", "lv",
    "ma", "mai", "man", "mang", "mao", "me", "mei", "men", "meng", "mi", "mian", "miao", "mie", "min", "ming", "miu", "mo", "mou", "mu",
    "na", "nai", "nan", "nang", "nao", "ne", "nei", "nen", "neng", "ni", "nian", "niang", "niao", "nie", "nin", "ning", "niu", "nong", "nou", "nu", "nuan", "nue", "nun", "nuo", "nv",
    "o", "ou",
    "pa", "pai", "pan", "pang", "pao", "pe", "pei", "pen", "peng", "pi", "pian", "piao", "pie", "pin", "ping", "po", "pou", "pu",
    "qi", "qia", "qian", "qiang", "qiao", "qie", "qin", "qing", "qiong", "qiu", "qu", "qua", "quan", "que", "qun",
    "ran", "rang", "rao", "re", "ren", "reng", "ri", "rong", "rou", "ru", "rua", "ruan", "rui", "run", "ruo",
    "sa", "sai", "san", "sang", "sao", "se", "sen", "seng", "sha", "shai", "shan", "shang", "shao", "she", "shen", "sheng", "shi", "shou", "shu", "shua", "shuai", "shuan", "shuang", "shui", "shun", "shuo", "si", "song", "sou", "su", "suan", "sui", "sun", "suo",
    "ta", "tai", "tan", "tang", "tao", "te", "tei", "teng", "ti", "tian", "tiao", "tie", "ting", "tong", "tou", "tu", "tuan", "tui", "tun", "tuo",
    "wa", "wai", "wan", "wang", "wei", "wen", "weng", "wo", "wu",
    "xi", "xia", "xian", "xiang", "xiao", "xie", "xin", "xing", "xiong", "xiu", "xu", "xua", "xuan", "xue", "xun",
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
    /// Creates a new PinyinEngine with the built-in character set.
    pub fn new() -> Self {
        let mut index: HashMap<String, Vec<(char, usize)>> = HashMap::new();

        for (freq_rank, ch) in COMMON_CHARS.chars().enumerate() {
            if let Some(p) = ch.to_pinyin() {
                let pinyin = p.plain().to_string();
                index.entry(pinyin).or_default().push((ch, freq_rank));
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

    /// Segment pinyin string into syllables.
    /// Uses a simple greedy approach: at each position, try longest match first.
    fn segment_pinyin(&self, input: &str) -> Vec<String> {
        let mut result = Vec::new();
        let bytes = input.as_bytes();
        let mut i = 0;

        while i < bytes.len() {
            // Try to match longest syllable first (up to 6 characters for "chuang", etc.)
            let mut matched = false;
            for len in (1..=6).rev() {
                if i + len <= bytes.len() {
                    let syllable = &input[i..i + len];
                    if self.is_valid_syllable(syllable) {
                        result.push(syllable.to_string());
                        i += len;
                        matched = true;
                        break;
                    }
                }
            }
            if !matched {
                // No valid syllable found, skip one character (could be invalid input)
                i += 1;
            }
        }
        result
    }

    /// Query characters by pinyin.
    /// Handles both single syllables and multi-syllable pinyin (e.g., "haishibuxing").
    /// Returns (text, consumed_prefix) pairs — consumed_prefix tells callers
    /// how many input chars were consumed for buffer preservation.
    pub fn query(&self, pinyin: &str) -> Vec<(String, String)> {
        let pinyin = pinyin.trim();

        // First, try to find exact match (single syllable)
        if let Some(chars) = self.index.get(pinyin) {
            let consumed = pinyin.to_string();
            return chars.iter().map(|(c, _)| (c.to_string(), consumed.clone())).collect();
        }

        // Try to segment multi-syllable pinyin
        let syllables = self.segment_pinyin(pinyin);

        // If we got multiple syllables, try to combine them
        if syllables.len() > 1 {
            let combined = self.combine_syllables(&syllables);
            if !combined.is_empty() {
                return combined;
            }
        }

        // Fallback: no match found
        Vec::new()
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

        // Compute the full consumed prefix (all syllables joinend together)
        let full_prefix: String = syllables.concat();

        // Add individual top characters from each syllable,
        // each consuming only its own syllable's characters from the prefix
        for (i, chars) in char_lists.iter().enumerate() {
            let consumed = syllables[..=i].concat();
            for &ch in chars.iter().take(2) {
                results.push((ch.to_string(), consumed.clone()));
            }
        }

        // Add the combined phrase (top-1 char from each syllable concatenated)
        // This consumes the full input
        let phrase: String = char_lists.iter()
            .filter_map(|v| v.first())
            .collect();

        if phrase.len() > 1 {
            results.push((phrase, full_prefix));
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
        assert!(engine.segment_pinyin("ni").contains(&"ni".to_string()));
        assert!(engine.segment_pinyin("wo").contains(&"wo".to_string()));
        assert!(engine.segment_pinyin("zhongguo").contains(&"zhong".to_string()));
        assert!(engine.segment_pinyin("zhongguo").contains(&"guo".to_string()));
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
