import Foundation

// MARK: - Language / candidates

public enum Language: String, Codable, Sendable, CaseIterable {
    case zh
    case en
    case code
    case mixed
}

public enum CandidateSource: String, Codable, Sendable {
    /// Pulled from the in-memory trie (rule-based prefix match).
    case rule
    /// Pulled from the long-term memory (learned entry).
    case learned
    /// Suggested by the LLM re-ranker.
    case llm
    /// Imported from a user-supplied dictionary.
    case manual
    /// Matched via pinyin → Chinese lookup.
    case pinyin
    /// Suggested by the bundled English word-frequency list.
    case english
}

public struct Candidate: Codable, Sendable, Identifiable, Hashable {
    public let text: String
    public let source: CandidateSource
    public var score: Float
    public var frequency: Int64
    /// Pinyin prefix consumed by this candidate; the remainder stays in the
    /// composition buffer.
    public let consumed: String?

    public var id: String { text }

    public init(
        text: String,
        source: CandidateSource,
        score: Float,
        frequency: Int64,
        consumed: String? = nil
    ) {
        self.text = text
        self.source = source
        self.score = score
        self.frequency = frequency
        self.consumed = consumed
    }
}

public struct CandidateResponse: Codable, Sendable {
    public var candidates: [Candidate]
    public let query: String
    public let elapsedUS: Int

    public init(candidates: [Candidate], query: String, elapsedUS: Int) {
        self.candidates = candidates
        self.query = query
        self.elapsedUS = elapsedUS
    }
}

// MARK: - Memory models

public struct Entry: Codable, Sendable, Identifiable, Hashable {
    public let id: Int64
    public let content: String
    public let language: String
    public let frequency: Int64
    public let lastSeen: Int64
    public let source: String

    public init(
        id: Int64,
        content: String,
        language: String,
        frequency: Int64,
        lastSeen: Int64,
        source: String
    ) {
        self.id = id
        self.content = content
        self.language = language
        self.frequency = frequency
        self.lastSeen = lastSeen
        self.source = source
    }

    enum CodingKeys: String, CodingKey {
        case id, content, language, frequency, source
        case lastSeen = "last_seen"
    }
}

public struct HistoryRow: Codable, Sendable, Identifiable, Hashable {
    public let id: Int64
    public let sessionID: String
    public let context: String?
    public let typed: String?
    public let chosen: String?
    public let source: String?
    public let timestamp: Int64

    public init(
        id: Int64,
        sessionID: String,
        context: String?,
        typed: String?,
        chosen: String?,
        source: String?,
        timestamp: Int64
    ) {
        self.id = id
        self.sessionID = sessionID
        self.context = context
        self.typed = typed
        self.chosen = chosen
        self.source = source
        self.timestamp = timestamp
    }

    enum CodingKeys: String, CodingKey {
        case id, context, typed, chosen, source, timestamp
        case sessionID = "session_id"
    }
}

public struct MemoryStats: Codable, Sendable {
    public let totalEntries: Int64
    public let totalInputs: Int64
    public let todayInputs: Int64
    public let topWords: [Entry]
    public let recentlyAdded: [Entry]

    public init(
        totalEntries: Int64,
        totalInputs: Int64,
        todayInputs: Int64,
        topWords: [Entry],
        recentlyAdded: [Entry]
    ) {
        self.totalEntries = totalEntries
        self.totalInputs = totalInputs
        self.todayInputs = todayInputs
        self.topWords = topWords
        self.recentlyAdded = recentlyAdded
    }

    enum CodingKeys: String, CodingKey {
        case topWords = "top_words"
        case recentlyAdded = "recently_added"
        case totalEntries = "total_entries"
        case totalInputs = "total_inputs"
        case todayInputs = "today_inputs"
    }
}

public struct ImportResult: Codable, Sendable, Equatable {
    public let inserted: Int
    public let skipped: Int

    public init(inserted: Int, skipped: Int) {
        self.inserted = inserted
        self.skipped = skipped
    }
}

// MARK: - LLM configuration

public struct LLMConfig: Codable, Sendable, Equatable {
    public var baseURL: String
    public var apiKey: String
    public var model: String
    /// Hard timeout for the LLM call (ms).
    public var timeoutMS: UInt64

    public init(baseURL: String, apiKey: String, model: String, timeoutMS: UInt64) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.timeoutMS = timeoutMS
    }

    public static let `default` = LLMConfig(
        baseURL: "https://api.openai.com/v1",
        apiKey: "",
        model: "gpt-4o-mini",
        timeoutMS: 250
    )

    enum CodingKeys: String, CodingKey {
        case model
        case baseURL = "base_url"
        case apiKey = "api_key"
        case timeoutMS = "timeout_ms"
    }
}
