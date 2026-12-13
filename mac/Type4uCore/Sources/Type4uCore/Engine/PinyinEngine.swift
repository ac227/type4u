import Foundation

/// Pinyin → Chinese reverse lookup.
///
/// The bundled `pinyin-index.json` was generated once from the previous Rust
/// engine (which used the `pinyin` crate), so full CJK coverage matches the
/// original implementation. Its per-syllable ordering was then re-sorted by
/// character weights from Rime's `pinyin_simp` dictionary (Apache-2.0).
/// `pinyin-words.json` and `pinyin-abbrev.json` merge Rime's word entries with
/// the jieba dictionary (MIT), ranked by a blend of both frequency tables.
/// See `Resources/NOTICE.md`.
public final class PinyinEngine {
    private let index: [String: [Character]]
    private let words: [String: [String]]
    private let abbreviations: [String: [String]]
    private let charPinyin: [Character: String]
    private let validSyllables: Set<String>

    public init() throws {
        guard let url = CoreResources.url(forResource: "pinyin-index", withExtension: "json") else {
            throw PinyinEngineError.missingResource
        }
        let data = try Data(contentsOf: url)
        let raw = try JSONDecoder().decode([String: [String]].self, from: data)

        var index: [String: [Character]] = [:]
        var charPinyin: [Character: String] = [:]
        index.reserveCapacity(raw.count)
        for (pinyin, texts) in raw {
            var chars: [Character] = []
            chars.reserveCapacity(texts.count)
            for text in texts {
                guard let ch = text.first, text.count == 1 else { continue }
                chars.append(ch)
                if charPinyin[ch] == nil {
                    charPinyin[ch] = pinyin
                }
            }
            index[pinyin] = chars
        }

        self.index = index
        self.charPinyin = charPinyin
        self.validSyllables = Set(Self.syllableList)

        if let wordsURL = CoreResources.url(forResource: "pinyin-words", withExtension: "json"),
           let wordsData = try? Data(contentsOf: wordsURL),
           let words = try? JSONDecoder().decode([String: [String]].self, from: wordsData) {
            self.words = words
        } else {
            self.words = [:]
        }

        if let abbrevURL = CoreResources.url(forResource: "pinyin-abbrev", withExtension: "json"),
           let abbrevData = try? Data(contentsOf: abbrevURL),
           let abbreviations = try? JSONDecoder().decode([String: [String]].self, from: abbrevData) {
            self.abbreviations = abbreviations
        } else {
            self.abbreviations = [:]
        }
    }

    public enum PinyinEngineError: Error, LocalizedError {
        case missingResource

        public var errorDescription: String? {
            "Missing pinyin-index.json resource"
        }
    }

    public func isPinyin(_ input: String) -> Bool {
        !input.isEmpty && input.allSatisfy { $0.isASCII && $0.isLowercase }
    }

    public func isValidSyllable(_ s: String) -> Bool {
        validSyllables.contains(s)
    }

    /// True if `s` is the beginning of at least one valid syllable.
    private func isSyllablePrefix(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        return validSyllables.contains { $0.hasPrefix(s) }
    }

    /// Query characters/phrases by pinyin. Returns (text, consumedPrefix)
    /// pairs; `consumedPrefix` is the part of the input this candidate uses.
    public func query(_ pinyin: String) -> [(text: String, consumed: String)] {
        let pinyin = pinyin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pinyin.isEmpty, pinyin.allSatisfy({ $0.isASCII }) else { return [] }

        if let chars = index[pinyin] {
            return chars.map { (String($0), pinyin) }
        }

        var results: [(text: String, consumed: String)] = []
        // Whole-input dictionary words come first: they beat the naive
        // first-character phrase (which would give 神么 for "shenme").
        for text in words[pinyin] ?? [] {
            results.append((text, pinyin))
        }
        // Initial-letter shorthand ("nh" → 你好, "bj" → 北京).
        for text in abbreviations[pinyin] ?? []
        where !results.contains(where: { $0.text == text && $0.consumed == pinyin }) {
            results.append((text, pinyin))
        }

        let (syllables, consumedCount) = segmentBest(pinyin)
        guard !syllables.isEmpty else { return results }

        let chars = Array(pinyin)
        let remainder = String(chars[consumedCount...])
        if !remainder.isEmpty && !isSyllablePrefix(remainder) {
            return results
        }
        for item in combineSyllables(syllables)
        where !results.contains(where: { $0.text == item.0 && $0.consumed == item.1 }) {
            results.append(item)
        }
        return results
    }

    public func queryLimited(_ pinyin: String, max: Int) -> [(text: String, consumed: String)] {
        Array(query(pinyin).prefix(max))
    }

    /// True when `text` came from a bundled dictionary (full pinyin or
    /// initial-letter shorthand), rather than a naive first-character
    /// combination. Used to keep real words above guessed phrases.
    public func isDictionaryMatch(_ text: String, consumed: String) -> Bool {
        words[consumed]?.contains(text) == true
            || abbreviations[consumed]?.contains(text) == true
    }

    // MARK: - Segmentation

    /// Best-effort segmentation: DFS longest-match-first WITH backtracking.
    /// Returns the syllables and the number of input characters consumed.
    private func segmentBest(_ input: String) -> ([String], Int) {
        let chars = Array(input)
        var best = (syllables: [String](), consumed: 0, acceptable: false)
        var acc: [String] = []
        var visited = Set<Int>()
        segmentDFS(chars, 0, &acc, &visited, &best)
        return (best.syllables, best.consumed)
    }

    private func segmentDFS(
        _ chars: [Character],
        _ pos: Int,
        _ acc: inout [String],
        _ visited: inout Set<Int>,
        _ best: inout (syllables: [String], consumed: Int, acceptable: Bool)
    ) {
        let rem = String(chars[pos...])
        let ok = rem.isEmpty || isSyllablePrefix(rem)
        let improves = ok != best.acceptable ? ok : pos > best.consumed
        if improves {
            best = (acc, pos, ok)
        }

        // Fully consumed with a valid segmentation — nothing can beat this.
        if best.acceptable && best.consumed == chars.count { return }

        // Each position's subtree outcome is path-independent — visit once.
        guard visited.insert(pos).inserted else { return }

        let maxLength = min(6, chars.count - pos)
        guard maxLength > 0 else { return }
        for length in stride(from: maxLength, through: 1, by: -1) {
            let syllable = String(chars[pos..<(pos + length)])
            guard validSyllables.contains(syllable) else { continue }
            acc.append(syllable)
            segmentDFS(chars, pos + length, &acc, &visited, &best)
            acc.removeLast()
            if best.acceptable && best.consumed == chars.count { return }
        }
    }

    private func combineSyllables(_ syllables: [String]) -> [(String, String)] {
        guard !syllables.isEmpty else { return [] }

        var results: [(String, String)] = []
        func append(_ item: (String, String)) {
            if !results.contains(where: { $0.0 == item.0 && $0.1 == item.1 }) {
                results.append(item)
            }
        }

        // Phrases first, longest first; each consumes exactly the syllables
        // it covers so the remaining input stays in the buffer. Prefer
        // dictionary words; only spans with no entry fall back to the naive
        // first-character combination.
        if syllables.count >= 2 {
            for end in stride(from: syllables.count, through: 2, by: -1) {
                let consumed = syllables[0..<end].joined()
                if let candidates = words[consumed] {
                    for text in candidates {
                        append((text, consumed))
                    }
                } else {
                    let phraseChars = syllables[0..<end].compactMap { index[$0]?.first }
                    guard phraseChars.count == end else { continue }
                    append((String(phraseChars), consumed))
                }
            }
        }

        // Single characters from the FIRST syllable only.
        let firstConsumed = syllables[0]
        for ch in (index[firstConsumed] ?? []).prefix(4) {
            append((String(ch), firstConsumed))
        }
        return results
    }

    // MARK: - Memory-entry scoring

    /// Concatenated full pinyin plus first letters for Chinese characters.
    public func tokenize(_ input: String) -> (full: String, first: String) {
        var full = ""
        var first = ""
        for ch in input {
            guard let pinyin = charPinyin[ch] else { continue }
            full += pinyin
            if let initial = pinyin.first {
                first.append(initial)
            }
        }
        return (full, first)
    }

    /// Score how well a lowercase ASCII query matches the pinyin of `text`.
    public func score(query: String, text: String) -> Float? {
        guard !query.isEmpty, query.allSatisfy({ $0.isASCII && $0.isLowercase }) else {
            return nil
        }
        let tokens = tokenize(text)
        if tokens.full.isEmpty { return nil }

        if tokens.full.hasPrefix(query) {
            let rest = tokens.full.count - query.count
            let lenBonus = 1.0 / (1.0 + Float(rest) * 0.05)
            return 0.9 * lenBonus
        }

        if tokens.first.hasPrefix(query) {
            let rest = tokens.first.count - query.count
            return 0.7 / (1.0 + Float(rest) * 0.1)
        }

        return nil
    }

    // MARK: - Syllable table

    private static let syllableList: [String] = [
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
    ]
}
