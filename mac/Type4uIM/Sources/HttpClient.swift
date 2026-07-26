import Foundation

/// HTTP client that calls the Type4u Rust engine daemon at 127.0.0.1:18765.
actor HttpClient {

    static let shared = HttpClient()

    private let baseURL = "http://127.0.0.1:18765"
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5.0
        config.timeoutIntervalForResource = 10.0
        self.session = URLSession(configuration: config)
    }

    // MARK: - GET /candidates

    struct CandidatesResponse: Codable {
        let candidates: [Candidate]
        let query: String
        let elapsed_us: UInt64
    }

    func getCandidates(prefix: String, context: String?) async -> CandidatesResponse {
        var components = URLComponents(string: "\(baseURL)/candidates")!
        components.queryItems = [
            URLQueryItem(name: "prefix", value: prefix)
        ]
        // URLQueryItem leaves '+' unencoded ('+' is a legal RFC 3986 query
        // char), but the Rust side parses application/x-www-form-urlencoded
        // where a literal '+' means SPACE. Encode it explicitly so a prefix
        // like "c++" survives the round-trip.
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else {
            return CandidatesResponse(candidates: [], query: prefix, elapsed_us: 0)
        }

        do {
            let (data, _) = try await session.data(from: url)
            return try JSONDecoder().decode(CandidatesResponse.self, from: data)
        } catch {
            NSLog("Type4uIM: getCandidates error: \(error.localizedDescription)")
            return CandidatesResponse(candidates: [], query: prefix, elapsed_us: 0)
        }
    }

    // MARK: - POST /record

    struct RecordPayload: Codable {
        let session_id: String
        let context: String?
        let typed: String?
        let chosen: String?
        let source: String?
    }

    func recordInput(
        sessionId: String,
        context: String?,
        typed: String?,
        chosen: String?,
        source: String?
    ) async {
        guard let url = URL(string: "\(baseURL)/record") else { return }
        let payload = RecordPayload(
            session_id: sessionId,
            context: context,
            typed: typed,
            chosen: chosen,
            source: source
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 0.5

        do {
            request.httpBody = try JSONEncoder().encode(payload)
            let (_, _) = try await session.data(for: request)
        } catch {
            NSLog("Type4uIM: recordInput error: \(error.localizedDescription)")
        }
    }

    // MARK: - GET /health

    struct HealthResponse: Codable {
        let status: String
        let version: String
    }

    func healthCheck() async -> Bool {
        guard let url = URL(string: "\(baseURL)/health") else { return false }
        do {
            let (data, _) = try await session.data(from: url)
            let resp = try JSONDecoder().decode(HealthResponse.self, from: data)
            return resp.status == "ok"
        } catch {
            return false
        }
    }
}
