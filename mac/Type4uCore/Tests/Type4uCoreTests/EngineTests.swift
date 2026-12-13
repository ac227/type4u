import Foundation
@testable import Type4uCore

func runTrieTests(_ t: TestContext) {
    t.run("prefix lookup") {
        let trie = Trie()
        trie.insert("hello")
        trie.insert("help")
        trie.insert("world")
        t.check(trie.prefixMatches("hel", limit: 10) == ["hello", "help"])
    }

    t.run("remove word") {
        let trie = Trie()
        trie.insert("hello")
        trie.insert("help")
        trie.remove("hello")
        t.check(trie.prefixMatches("hel", limit: 10) == ["help"])

        trie.insert("he")
        trie.remove("he")
        t.check(trie.prefixMatches("he", limit: 10) == ["help"])

        trie.remove("nothere")
        t.check(trie.prefixMatches("he", limit: 10) == ["help"])
    }
}

func runFrequencyTests(_ t: TestContext) {
    t.run("levenshtein") {
        t.check(FrequencyTable.levenshtein("kitten", "sitting") == 3)
        t.check(FrequencyTable.levenshtein("", "abc") == 3)
    }

    t.run("fuzzy match") {
        let table = FrequencyTable()
        table.increment("hello", language: "en", frequency: 1)
        table.increment("help", language: "en", frequency: 1)
        let hits = table.fuzzyMatches("helo", maxDistance: 1, limit: 5)
        t.check(hits.contains { $0.0 == "hello" })
    }
}

func runLanguageTests(_ t: TestContext) {
    t.run("detect Chinese") {
        t.check(CompletionEngine.detectLanguage("你好") == .zh)
    }

    t.run("detect English") {
        t.check(CompletionEngine.detectLanguage("hello world") == .en)
    }

    t.run("detect code") {
        t.check(CompletionEngine.detectLanguage("fn main()") == .code)
    }

    t.run("extract Chinese query") {
        t.check(CompletionEngine.extractQuery("你好世") == "你好世")
    }

    t.run("extract pinyin tail from mixed") {
        t.check(CompletionEngine.extractQuery("你好 zenmoban") == "zenmoban")
        t.check(CompletionEngine.extractQuery("你好 zen") == "zen")
        t.check(CompletionEngine.extractQuery("世界 nihao") == "nihao")
    }

    t.run("extract English query") {
        t.check(CompletionEngine.extractQuery("hello wor") == "wor")
    }
}

func runPinyinTests(_ t: TestContext) {
    t.run("basic query") {
        let engine = try PinyinEngine()
        let chars = engine.query("ni").map(\.text)
        t.check(!chars.isEmpty)
        t.check(chars.contains("你"))
        t.check(!engine.query("zhong").isEmpty)
    }

    t.run("frequency order") {
        let engine = try PinyinEngine()
        t.check(engine.query("ni").first?.text == "你")
        t.check(engine.query("gan").first?.text == "干", "gan → \(engine.query("gan").first?.text ?? "?")")
        t.check(engine.query("hao").first?.text == "好")
    }

    t.run("dictionary words beat naive combination") {
        let engine = try PinyinEngine()
        t.check(engine.query("shenme").first?.text == "什么",
                "shenme → \(engine.query("shenme").first?.text ?? "?")")
        t.check(engine.query("nimen").first?.text == "你们")
        t.check(engine.query("zenme").first?.text == "怎么")
        t.check(engine.query("ganme").first?.text == "干么")
        t.check(!engine.query("shenme").map(\.text).contains("神么"))
    }

    t.run("segmentation") {
        let engine = try PinyinEngine()
        t.check(!engine.query("haishibuxing").isEmpty)
        t.check(engine.query("haishibuxing").count >= 4)
    }

    t.run("backtracking segmentation") {
        let engine = try PinyinEngine()
        t.check(!engine.query("jianguo").isEmpty)
        t.check(!engine.query("xianggang").isEmpty)
    }

    t.run("full CJK fallback") {
        let engine = try PinyinEngine()
        t.check(engine.query("miao").map(\.text).contains("喵"))
    }

    t.run("singles only from first syllable") {
        let engine = try PinyinEngine()
        for (text, consumed) in engine.query("nihao") where text.count == 1 {
            t.check(consumed == "ni", "single \(text) consumed \(consumed)")
        }
    }

    t.run("rejects English words") {
        let engine = try PinyinEngine()
        t.check(engine.query("hello").isEmpty)
        t.check(engine.query("function").isEmpty)
        t.check(engine.query("the").isEmpty)
    }

    t.run("initial-letter shorthand") {
        let engine = try PinyinEngine()
        t.check(engine.query("nh").first?.text == "你好",
                "nh → \(engine.query("nh").first?.text ?? "?")")
        t.check(engine.query("bj").first?.text == "北京",
                "bj → \(engine.query("bj").first?.text ?? "?")")
        t.check(engine.query("sm").first?.text == "什么",
                "sm → \(engine.query("sm").first?.text ?? "?")")
        t.check(engine.query("zm").first?.text == "怎么",
                "zm → \(engine.query("zm").first?.text ?? "?")")
        t.check(engine.query("nh").first?.consumed == "nh")
    }

    t.run("expanded dictionary coverage") {
        let engine = try PinyinEngine()
        t.check(engine.query("yinhang").first?.text == "银行",
                "yinhang → \(engine.query("yinhang").first?.text ?? "?")")
        t.check(engine.query("rengongzhineng").first?.text == "人工智能",
                "rengongzhineng → \(engine.query("rengongzhineng").first?.text ?? "?")")
        t.check(engine.query("zhongguo").first?.text == "中国")
        t.check(engine.query("beijingdaxue").first?.text == "北京大学")
    }

    t.run("partial trailing syllable OK") {
        let engine = try PinyinEngine()
        let results = engine.query("nihaoz")
        t.check(!results.isEmpty)
        t.check(results.contains { $0.consumed == "nihao" })
    }

    t.run("phrase comes first") {
        let engine = try PinyinEngine()
        let results = engine.query("nihao")
        t.check(results[0].text.count > 1)
        t.check(results[0].consumed == "nihao")

        let long = engine.query("haishibuxing")
        t.check(long.prefix(8).contains { $0.text.count > 1 })
    }

    t.run("no duplicate chars for syllable") {
        let engine = try PinyinEngine()
        let texts = engine.query("zhong").map(\.text)
        t.check(texts.count == Set(texts).count)
    }

    t.run("is pinyin") {
        let engine = try PinyinEngine()
        t.check(engine.isPinyin("ni"))
        t.check(engine.isPinyin("zhongguo"))
        t.check(!engine.isPinyin(""))
        t.check(!engine.isPinyin("Ni"))
        t.check(!engine.isPinyin("ni!"))
    }

    t.run("memory entry scoring") {
        let engine = try PinyinEngine()
        t.check(engine.tokenize("你好").full == "nihao")
        t.check(engine.tokenize("你好").first == "nh")
        t.check(engine.score(query: "ni", text: "你好") != nil)
        t.check(engine.score(query: "nh", text: "你好") != nil)
        t.check(engine.score(query: "beijing", text: "北京") != nil)
        t.check(engine.score(query: "xyz", text: "你好") == nil)
        t.check(engine.score(query: "你", text: "你好") == nil)
    }
}

private func makePipelineSetup() throws -> (MemoryStore, CompletionEngine, PinyinEngine) {
    let memory = try MemoryStore(path: ":memory:")
    let words = ["你好", "你好世界", "今天", "hello", "hello world", "help"]
    _ = try memory.bulkUpsert(words, language: "mixed", source: "imported")

    var engine = CompletionEngine()
    for word in words {
        engine.insert(word, frequency: 1, language: "mixed")
    }
    return (memory, engine, try PinyinEngine())
}

func runCandidatePipelineTests(_ t: TestContext) {
    t.run("pinyin query finds real words from memory") {
        let (memory, engine, pinyin) = try makePipelineSetup()
        let response = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: "nihao"
        )
        t.check(response.query == "nihao")
        let texts = response.candidates.map(\.text)
        t.check(texts.contains("你好"), "expected 你好 in \(texts)")
        t.check(response.candidates.first?.text == "你好")
    }

    t.run("mixed mode surfaces English words") {
        let (memory, engine, pinyin) = try makePipelineSetup()
        let response = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: "api"
        )
        t.check(response.candidates.first?.text == "api",
                "api → \(response.candidates.prefix(3).map(\.text))")
        t.check(response.candidates.first?.source == .english)

        let hello = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: "hello"
        )
        _ = try require(hello.candidates.first { $0.text == "hello" })
        t.check(hello.candidates.first?.text == "hello")

        let shanghai = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: "shanghai"
        )
        t.check(shanghai.candidates.first?.text == "上海",
                "shanghai → \(shanghai.candidates.prefix(3).map(\.text))")

        let gan = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: "gan"
        )
        t.check(gan.candidates.first?.text == "干",
                "gan → \(gan.candidates.prefix(3).map(\.text))")
        if let ganEnglish = gan.candidates.first(where: { $0.text == "gan" }) {
            t.check(ganEnglish.score < gan.candidates.first!.score)
        }
    }

    t.run("two-letter queries skip English prefix noise") {
        let (memory, engine, pinyin) = try makePipelineSetup()
        for query in ["nh", "sm", "bj"] {
            let response = CandidatePipeline.generate(
                memory: memory, engine: engine, pinyinEngine: pinyin, prefix: query
            )
            let english = response.candidates.filter { $0.source == .english }
            t.check(english.allSatisfy { $0.text == query },
                    "\(query) leaked English completions: \(english.map(\.text))")
        }
    }

    t.run("English word produces no pinyin garbage") {
        let (memory, engine, pinyin) = try makePipelineSetup()
        let response = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: "hello"
        )
        let texts = response.candidates.map(\.text)
        t.check(texts.contains("hello"))
        let hasCJK = response.candidates.contains { candidate in
            candidate.text.contains { ("\u{4E00}"..."\u{9FFF}").contains($0) }
        }
        t.check(!hasCJK, "unexpected Chinese candidates for hello: \(texts)")
    }

    t.run("learned word not shadowed by trie") {
        let (memory, baseEngine, pinyin) = try makePipelineSetup()
        var engine = baseEngine
        for _ in 0..<10 {
            try memory.upsertEntry("你好世界", language: "zh", source: "learned")
            engine.insert("你好世界", frequency: 1, language: "zh")
        }
        let response = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: "你好"
        )
        let candidate = try require(response.candidates.first { $0.text == "你好世界" })
        t.check(candidate.score >= 0.7)
    }

    t.run("feedback nudges ranking") {
        let (memory, engine, pinyin) = try makePipelineSetup()
        let before = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: "hel"
        )
        t.check(!before.candidates.isEmpty)

        for _ in 0..<5 {
            try memory.recordFeedback(prefix: "hel", candidate: "help", accepted: true)
        }
        let after = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: "hel"
        )

        let helpBefore = try require(before.candidates.firstIndex { $0.text == "help" })
        let helpAfter = try require(after.candidates.firstIndex { $0.text == "help" })
        t.check(helpAfter <= helpBefore)

        let scoreBefore = try require(before.candidates.first { $0.text == "help" }).score
        let scoreAfter = try require(after.candidates.first { $0.text == "help" }).score
        t.check(scoreAfter > scoreBefore)
    }

    t.run("empty prefix yields empty response") {
        let (memory, engine, pinyin) = try makePipelineSetup()
        let response = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: ""
        )
        t.check(response.candidates.isEmpty)
        t.check(response.query.isEmpty)
    }

    t.run("scores respect README bands") {
        let (memory, baseEngine, pinyin) = try makePipelineSetup()
        var engine = baseEngine
        for _ in 0..<50 {
            try memory.upsertEntry("hello", language: "en", source: "learned")
            engine.insert("hello", frequency: 1, language: "en")
        }
        let response = CandidatePipeline.generate(
            memory: memory, engine: engine, pinyinEngine: pinyin, prefix: "hel"
        )
        for candidate in response.candidates {
            switch candidate.source {
            case .rule, .learned, .manual:
                t.check(
                    candidate.score <= 0.80 + 0.11,
                    "\(candidate.text) score \(candidate.score) above band"
                )
            default:
                break
            }
        }
    }
}
