import Foundation

public protocol LLMReranking: Sendable {
    /// Re-order (and possibly expand) rule-based candidates.
    func rerank(
        prefix: String,
        context: String?,
        candidates: [String]
    ) async throws -> [String]
}

public enum LLMError: Error, LocalizedError {
    case invalidURL
    case emptyAPIKey
    case http(status: Int, body: String)
    case invalidResponse
    case timeout(milliseconds: UInt64)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "API 地址无效"
        case .emptyAPIKey:
            return "API key 为空"
        case .http(let status, let body):
            return "LLM 错误 \(status): \(body)"
        case .invalidResponse:
            return "LLM 响应格式无效"
        case .timeout(let milliseconds):
            return "请求超时（>\(milliseconds)ms）"
        }
    }
}

/// OpenAI-compatible chat-completions re-ranker. Works with OpenAI, Claude
/// gateways, Ollama, vLLM and any other compatible endpoint.
public struct OpenAIReranker: LLMReranking {
    public let config: LLMConfig
    private let session: URLSession

    public init(config: LLMConfig) {
        self.config = config
        let configuration = URLSessionConfiguration.ephemeral
        let timeout = max(config.timeoutMS, 100)
        configuration.timeoutIntervalForRequest = TimeInterval(timeout) / 1_000
        configuration.timeoutIntervalForResource = TimeInterval(timeout) / 1_000
        self.session = URLSession(configuration: configuration)
    }

    public func rerank(
        prefix: String,
        context: String?,
        candidates: [String]
    ) async throws -> [String] {
        guard !config.apiKey.isEmpty else { return [] }

        var base = config.baseURL
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/chat/completions") else {
            throw LLMError.invalidURL
        }

        let system = "You re-rank and expand input-method candidates. Given the user's partial input and a set of rule-based candidates, return the best 5 suggestions as a JSON array of strings, most relevant first. Output ONLY valid JSON."
        let user = "Prefix: \"\(prefix)\"\nContext: \"\(context ?? "")\"\nRule candidates: \(candidates)\nReturn JSON array of 5 strings."

        let body: [String: Any] = [
            "model": config.model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
            "temperature": 0.2,
            "max_tokens": 120,
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LLMError.invalidResponse
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        guard (200..<300).contains(http.statusCode) else {
            throw LLMError.http(status: http.statusCode, body: text)
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        let content = decoded.choices.first?.message.content ?? ""
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = trimmed.firstIndex(of: "["),
           let end = trimmed.lastIndex(of: "]"),
           start <= end,
           let arrayData = String(trimmed[start...end]).data(using: .utf8),
           let array = try? JSONDecoder().decode([String].self, from: arrayData) {
            return array
        }
        return []
    }

    private struct ChatResponse: Decodable {
        let choices: [Choice]
    }

    private struct Choice: Decodable {
        let message: Message
    }

    private struct Message: Decodable {
        let content: String
    }
}
