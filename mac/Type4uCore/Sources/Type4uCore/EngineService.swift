import Foundation

/// The single entry point to the completion engine and long-term memory.
///
/// Everything is serialized through this actor: the IMK controller, the
/// settings UI and the trial editor all `await` the same instance, so SQLite
/// and the in-memory trie never need external locking.
public actor EngineService {
    public static let shared: EngineService = {
        do {
            return try EngineService()
        } catch {
            fatalError("Type4u 引擎初始化失败: \(error)")
        }
    }()

    private let memory: MemoryStore
    private let pinyinEngine: PinyinEngine
    private var engine: CompletionEngine
    private var llmConfig: LLMConfig?
    private var reranker: (any LLMReranking)?

    public nonisolated let databasePath: String

    public static let llmConfigKey = "llm_config"

    public init(databasePath: String? = nil) throws {
        let path: String
        if let databasePath {
            path = databasePath
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            )[0]
            let directory = appSupport.appendingPathComponent(
                "com.type4u.inputmethod",
                isDirectory: true
            )
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            path = directory.appendingPathComponent("type4u.db").path
        }

        let memory = try MemoryStore(path: path)
        let pinyinEngine = try PinyinEngine()
        // Decode the English list while the engine is starting rather than on
        // the first keystroke.
        _ = EnglishLexicon.shared

        // First-run seed, then warm the in-memory engine from the database.
        if (try? memory.totalEntries()) == 0 {
            _ = try? memory.bulkUpsert(Self.demoWords, language: "mixed", source: "imported")
        }

        var engine = CompletionEngine()
        for entry in (try? memory.allEntries()) ?? [] {
            engine.insert(
                entry.content,
                frequency: UInt32(clamping: entry.frequency),
                language: entry.language
            )
        }

        var config: LLMConfig?
        if let json = try? memory.getConfig(Self.llmConfigKey),
           let data = json.data(using: .utf8) {
            config = try? JSONDecoder().decode(LLMConfig.self, from: data)
        }

        self.memory = memory
        self.pinyinEngine = pinyinEngine
        self.engine = engine
        self.llmConfig = config
        self.databasePath = path
        if let config, !config.apiKey.isEmpty {
            self.reranker = OpenAIReranker(config: config)
        } else {
            self.reranker = nil
        }
    }

    // MARK: - Candidates

    public func candidates(prefix: String, context: String? = nil) async -> CandidateResponse {
        var response = CandidatePipeline.generate(
            memory: memory,
            engine: engine,
            pinyinEngine: pinyinEngine,
            prefix: prefix
        )
        if let reranker, let config = llmConfig {
            response = await CandidatePipeline.applyLLMRerank(
                response,
                reranker: reranker,
                context: context,
                timeoutMS: config.timeoutMS
            )
        }
        return response
    }

    // MARK: - Recording

    public func recordInput(
        sessionID: String,
        context: String? = nil,
        typed: String? = nil,
        chosen: String? = nil,
        source: String? = nil
    ) throws {
        try memory.recordInput(
            sessionID: sessionID,
            context: context,
            typed: typed,
            chosen: chosen,
            source: source
        )

        if let word = chosen, !word.isEmpty {
            let language = Self.languageString(word)
            try memory.upsertEntry(word, language: language, source: "learned")
            engine.insert(word, frequency: 1, language: language)
        }

        if let typed, let chosen {
            try memory.recordFeedback(prefix: typed, candidate: chosen, accepted: true)
        }
    }

    // MARK: - Memory queries

    public func stats() throws -> MemoryStats {
        MemoryStats(
            totalEntries: try memory.totalEntries(),
            totalInputs: try memory.totalInputs(),
            todayInputs: try memory.todayInputs(),
            topWords: try memory.topEntries(10),
            recentlyAdded: try memory.recentEntries(10)
        )
    }

    public func history(limit: Int = 50) throws -> [HistoryRow] {
        try memory.recentHistory(limit)
    }

    public func exportEntries() throws -> [Entry] {
        try memory.exportEntries()
    }

    public func importWords(
        _ words: [String],
        language: String = "mixed",
        source: String = "imported"
    ) throws -> ImportResult {
        let result = try memory.bulkUpsert(words, language: language, source: source)
        for word in words {
            let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                engine.insert(trimmed, frequency: 1, language: language)
            }
        }
        return result
    }

    @discardableResult
    public func forgetEntry(_ content: String) throws -> Bool {
        let deleted = try memory.forgetEntry(content)
        engine.remove(content)
        return deleted
    }

    @discardableResult
    public func seedDemoDictionary() throws -> ImportResult {
        let result = try memory.bulkUpsert(Self.demoWords, language: "mixed", source: "imported")
        for word in Self.demoWords {
            engine.insert(word, frequency: 1, language: "mixed")
        }
        return result
    }

    // MARK: - LLM configuration

    public func setLLMConfig(_ config: LLMConfig) throws {
        let data = try JSONEncoder().encode(config)
        guard let json = String(data: data, encoding: .utf8) else {
            throw LLMError.invalidResponse
        }
        try memory.setConfig(Self.llmConfigKey, value: json)
        llmConfig = config
        reranker = config.apiKey.isEmpty ? nil : OpenAIReranker(config: config)
    }

    public func getLLMConfig() throws -> LLMConfig? {
        if let llmConfig { return llmConfig }
        guard let json = try memory.getConfig(Self.llmConfigKey),
              let data = json.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(LLMConfig.self, from: data)
    }

    /// Fire a real request against the supplied config. Returns the model's
    /// raw suggestions on success.
    public func probeLLM(_ config: LLMConfig) async throws -> [String] {
        guard !config.apiKey.isEmpty else {
            throw LLMError.emptyAPIKey
        }

        var probe = config
        probe.timeoutMS = max(probe.timeoutMS, 5_000)
        let client = OpenAIReranker(config: probe)
        let timeout = Double(probe.timeoutMS + 500) / 1_000

        let result: [String]? = await withTaskGroup(of: [String]?.self) { group in
            group.addTask {
                try? await client.rerank(
                    prefix: "ni",
                    context: "你好，",
                    candidates: ["你好", "你们"]
                )
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }

        guard let result else {
            throw LLMError.timeout(milliseconds: probe.timeoutMS)
        }
        return result
    }

    // MARK: - Helpers

    public static func languageString(_ word: String) -> String {
        switch CompletionEngine.detectLanguage(word) {
        case .zh: return "zh"
        case .en: return "en"
        case .code: return "code"
        case .mixed: return "mixed"
        }
    }

    public static let demoWords: [String] = [
        "你好", "你好世界", "今天", "明天", "昨天", "谢谢", "再见",
        "请问", "麻烦", "可以", "我们", "他们", "工作", "学习",
        "生活", "喜欢", "想要", "需要", "项目", "想法",
        "hello", "hello world", "hey there", "the quick brown fox",
        "function", "type4u", "input method", "memory",
        "completion", "candidate", "const", "let", "return",
        "import", "export", "async", "await", "impl", "struct",
        "enum", "pub", "println!", "console.log",
    ]
}
