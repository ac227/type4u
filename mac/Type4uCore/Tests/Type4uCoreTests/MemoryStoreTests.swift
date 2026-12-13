import Foundation
@testable import Type4uCore

func runMemoryStoreTests(_ t: TestContext) {
    func makeStore() throws -> MemoryStore {
        try MemoryStore(path: ":memory:")
    }

    t.run("upsert increments frequency") {
        let store = try makeStore()
        try store.upsertEntry("你好", language: "zh", source: "learned")
        try store.upsertEntry("你好", language: "zh", source: "learned")
        t.check(try store.findEntry("你好")?.frequency == 2)
    }

    t.run("bulk upsert is idempotent") {
        let store = try makeStore()
        let words = ["你好", "hello", "你好"]
        let first = try store.bulkUpsert(words, language: "mixed", source: "imported")
        t.check(first.inserted == 2)
        t.check(first.skipped == 1)

        let second = try store.bulkUpsert(words, language: "mixed", source: "imported")
        t.check(second.inserted == 0)
        t.check(second.skipped == 3)
    }

    t.run("prefix escapes wildcards") {
        let store = try makeStore()
        _ = try store.bulkUpsert(["100%", "100x", "abc"], language: "mixed", source: "imported")
        let hits = try store.prefixEntries("100%", limit: 10).map(\.content)
        t.check(hits == ["100%"])
    }

    t.run("feedback acceptance") {
        let store = try makeStore()
        for _ in 0..<3 {
            try store.recordFeedback(prefix: "ni", candidate: "你", accepted: true)
        }
        try store.recordFeedback(prefix: "ni", candidate: "你", accepted: false)
        t.check(abs(try store.feedbackAcceptance(prefix: "ni", candidate: "你") - 0.75) < 0.001)
        t.check(abs(try store.feedbackAcceptance(prefix: "ni", candidate: "泥") - 0.5) < 0.001)
    }

    t.run("forget entry") {
        let store = try makeStore()
        _ = try store.bulkUpsert(["你好"], language: "zh", source: "imported")
        t.check(try store.forgetEntry("你好"))
        t.check(try store.findEntry("你好") == nil)
        t.check(!(try store.forgetEntry("你好")))
    }

    t.run("config round trip") {
        let store = try makeStore()
        t.check(try store.getConfig("llm_config") == nil)
        try store.setConfig("llm_config", value: #"{"model":"x"}"#)
        t.check(try store.getConfig("llm_config") == #"{"model":"x"}"#)
        try store.setConfig("llm_config", value: #"{"model":"y"}"#)
        t.check(try store.getConfig("llm_config") == #"{"model":"y"}"#)
    }

    t.run("history and counts") {
        let store = try makeStore()
        try store.recordInput(
            sessionID: "s1",
            context: nil,
            typed: "nihao",
            chosen: "你好",
            source: "imk"
        )
        let history = try store.recentHistory(10)
        t.check(history.count == 1)
        t.check(history[0].sessionID == "s1")
        t.check(history[0].typed == "nihao")
        t.check(history[0].chosen == "你好")
        t.check(try store.totalInputs() == 1)
        t.check(try store.todayInputs() == 1)
    }

    t.run("top and recent entries") {
        let store = try makeStore()
        _ = try store.bulkUpsert(["a", "b"], language: "mixed", source: "imported")
        try store.upsertEntry("b", language: "mixed", source: "learned")
        t.check(try store.topEntries(10).first?.content == "b")
        t.check(try store.recentEntries(10).count == 2)
        t.check(try store.totalEntries() == 2)
    }

    t.run("LLM config compatibility") {
        let store = try makeStore()
        let json = #"{"base_url":"https://api.openai.com/v1","api_key":"sk-x","model":"gpt-4o-mini","timeout_ms":3000}"#
        try store.setConfig("llm_config", value: json)
        let data = try require(try store.getConfig("llm_config")?.data(using: .utf8))
        let config = try JSONDecoder().decode(LLMConfig.self, from: data)
        t.check(config.baseURL == "https://api.openai.com/v1")
        t.check(config.apiKey == "sk-x")
        t.check(config.model == "gpt-4o-mini")
        t.check(config.timeoutMS == 3000)
    }

    t.run("entry JSON uses snake case") {
        let entry = Entry(
            id: 1,
            content: "你好",
            language: "zh",
            frequency: 2,
            lastSeen: 123,
            source: "learned"
        )
        let data = try JSONEncoder().encode(entry)
        let json = try require(String(data: data, encoding: .utf8))
        t.check(json.contains("\"last_seen\""))
        t.check(!json.contains("lastSeen"))
    }
}
