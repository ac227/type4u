import Foundation

/// Shared candidate-generation pipeline.
///
/// This is a direct port of the previous Rust implementation so both the
/// input method and the trial editor share identical behaviour.
public enum CandidatePipeline {
    public static let maxCandidates = 8

    public static func generate(
        memory: MemoryStore,
        engine: CompletionEngine,
        pinyinEngine: PinyinEngine,
        prefix: String,
        english: EnglishLexicon = .shared
    ) -> CandidateResponse {
        let start = DispatchTime.now().uptimeNanoseconds
        let query = CompletionEngine.extractQuery(prefix)
        var candidates: [Candidate] = []
        var seen = Set<String>()

        func elapsedMicroseconds() -> Int {
            Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000)
        }

        if query.isEmpty {
            return CandidateResponse(candidates: [], query: "", elapsedUS: elapsedMicroseconds())
        }

        // 1) Rule-based trie matches (README score band 0.50–0.80).
        for hit in engine.trie.prefixMatches(query, limit: maxCandidates) {
            guard seen.insert(hit).inserted else { continue }
            let frequency = ((try? memory.findEntry(hit)) ?? nil)?.frequency ?? 1
            let score = Float(min(0.5 + log1p(Double(frequency)) * 0.05, 0.80))
            candidates.append(
                Candidate(
                    text: hit,
                    source: .rule,
                    score: score,
                    frequency: frequency
                )
            )
        }

        // 2) Long-term memory prefix matches (0.70–0.80). A word already found
        //    via the trie is upgraded here — the memory match is stronger.
        let learned = (try? memory.prefixEntries(query, limit: maxCandidates)) ?? []
        for entry in learned {
            let score = Float(min(0.7 + log1p(Double(entry.frequency)) * 0.1, 0.80))
            let source: CandidateSource = ["manual", "imported"].contains(entry.source)
                ? .manual
                : .learned

            if seen.insert(entry.content).inserted {
                candidates.append(
                    Candidate(
                        text: entry.content,
                        source: source,
                        score: score,
                        frequency: entry.frequency
                    )
                )
            } else if let index = candidates.firstIndex(where: { $0.text == entry.content }),
                      score > candidates[index].score {
                candidates[index].score = score
                let updated = candidates[index]
                candidates[index] = Candidate(
                    text: updated.text,
                    source: source,
                    score: score,
                    frequency: entry.frequency,
                    consumed: updated.consumed
                )
            }
        }

        // 3) Fuzzy fallback when we have very few results. The distance budget
        //    scales with query length so short queries aren't over-matched.
        let maxDistance: Int
        switch query.count {
        case 0...2: maxDistance = 0
        case 3...5: maxDistance = 1
        default: maxDistance = 2
        }
        if candidates.count < 3 && maxDistance > 0 {
            let fuzzy = engine.frequency.fuzzyMatches(
                query,
                maxDistance: maxDistance,
                limit: maxCandidates - candidates.count
            )
            for (text, distance) in fuzzy {
                guard seen.insert(text).inserted else { continue }
                let frequency = ((try? memory.findEntry(text)) ?? nil)?.frequency ?? 1
                let penalty = 1.0 / (1.0 + Float(distance))
                candidates.append(
                    Candidate(
                        text: text,
                        source: .rule,
                        score: 0.3 * penalty,
                        frequency: frequency
                    )
                )
            }
        }

        // 4) Pinyin results: dictionary words and initial-letter shorthand
        //    first, then naive first-character combinations and singles.
        if pinyinEngine.isPinyin(query) {
            for (text, consumed) in pinyinEngine.queryLimited(query, max: maxCandidates) {
                guard seen.insert(text).inserted else { continue }
                let score: Float
                if text.count == 1 {
                    score = 0.75
                } else if pinyinEngine.isDictionaryMatch(text, consumed: consumed) {
                    score = 0.85
                } else {
                    // A guessed phrase must not outrank a real English word.
                    score = 0.74
                }
                candidates.append(
                    Candidate(
                        text: text,
                        source: .pinyin,
                        score: score,
                        frequency: 1,
                        consumed: consumed
                    )
                )
            }
        }

        // 5) Bundled English word-frequency list (mixed Chinese/English
        //    input). Exact words rank above naive pinyin phrases; English
        //    prefix completions fill the rest.
        //
        //    A query that already has a real Chinese reading ("gan" → 干,
        //    "nihao" → 你好, "nh" → 你好) keeps Chinese on top: English is a
        //    fallback there, not a competitor. Latin words that merely happen
        //    to decompose into syllables ("api" → a+pi) still win.
        let hasChineseReading = candidates.contains { candidate in
            candidate.source == .pinyin
                && candidate.consumed == query
                && (candidate.text.count == 1
                    || pinyinEngine.isDictionaryMatch(candidate.text, consumed: query))
        }

        if query.count >= 2 {
            for match in english.prefixMatches(query, limit: maxCandidates) {
                guard seen.insert(match.text).inserted else { continue }
                let isExact = match.text == query
                // Prefix completions from two-letter queries ("nh" → nhl,
                // "sm" → sms) are noise; exact two-letter words still show.
                if !isExact && query.count < 3 { continue }

                let score: Float
                if isExact {
                    score = hasChineseReading ? 0.68 : 0.80
                } else {
                    let frequency = Float(
                        min(1.0, log10(Double(max(match.count, 1)) + 1) / 10.0)
                    )
                    let coverage = Float(query.count) / Float(max(match.text.count, 1))
                    let cap: Float = hasChineseReading ? 0.73 : 0.80
                    score = min(cap, 0.68 + 0.08 * frequency + 0.04 * coverage)
                }
                candidates.append(
                    Candidate(
                        text: match.text,
                        source: .english,
                        score: score,
                        frequency: 1,
                        consumed: query
                    )
                )
            }
        }

        // 6) Pinyin-aware memory search: real stored words rank above
        //    auto-combined phrases. An already-emitted word is upgraded.
        if pinyinEngine.isPinyin(query) {
            let topEntries = (try? memory.topEntries(1_000)) ?? []
            var matches: [(text: String, score: Float, frequency: Int64)] = []
            for entry in topEntries {
                if let score = pinyinEngine.score(query: query, text: entry.content) {
                    matches.append((entry.content, score, entry.frequency))
                }
            }
            matches.sort { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.frequency > rhs.frequency
            }

            var budget = maxCandidates - candidates.count
            for match in matches {
                let newScore = 0.85 + match.score * 0.15
                if let index = candidates.firstIndex(where: { $0.text == match.text }) {
                    if newScore > candidates[index].score {
                        let updated = candidates[index]
                        candidates[index] = Candidate(
                            text: updated.text,
                            source: updated.source,
                            score: newScore,
                            frequency: max(updated.frequency, match.frequency),
                            consumed: updated.consumed
                        )
                    }
                } else if budget > 0 {
                    seen.insert(match.text)
                    candidates.append(
                        Candidate(
                            text: match.text,
                            source: .pinyin,
                            score: newScore,
                            frequency: match.frequency
                        )
                    )
                    budget -= 1
                }
            }
        }

        // 7) Candidate feedback nudges the ranking. Neutral prior is 0.5.
        for index in candidates.indices {
            if let acceptance = try? memory.feedbackAcceptance(
                prefix: query,
                candidate: candidates[index].text
            ) {
                candidates[index].score += (acceptance - 0.5) * 0.2
            }
        }

        candidates.sort { $0.score > $1.score }
        return CandidateResponse(
            candidates: Array(candidates.prefix(maxCandidates)),
            query: query,
            elapsedUS: elapsedMicroseconds()
        )
    }

    /// Re-rank with the configured LLM, blocking for at most `timeoutMS`
    /// (+ a small margin). On any error or timeout the response is unchanged.
    public static func applyLLMRerank(
        _ response: CandidateResponse,
        reranker: any LLMReranking,
        context: String?,
        timeoutMS: UInt64
    ) async -> CandidateResponse {
        guard !response.query.isEmpty else { return response }

        let texts = response.candidates.map(\.text)
        let query = response.query
        let timeout = Double(max(timeoutMS, 100) + 250) / 1_000

        let order: [String]? = await withTaskGroup(of: [String]?.self) { group in
            group.addTask {
                do {
                    return try await reranker.rerank(
                        prefix: query,
                        context: context,
                        candidates: texts
                    )
                } catch {
                    return nil
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }

        guard let order, !order.isEmpty else { return response }

        var candidates = response.candidates
        for (index, text) in order.enumerated() {
            let boost = 0.95 - Float(index) * 0.03
            if let existing = candidates.firstIndex(where: { $0.text == text }) {
                candidates[existing].score = max(candidates[existing].score, boost)
            } else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                candidates.append(
                    Candidate(text: text, source: .llm, score: boost, frequency: 1)
                )
            }
        }

        candidates.sort { $0.score > $1.score }
        return CandidateResponse(
            candidates: Array(candidates.prefix(maxCandidates)),
            query: response.query,
            elapsedUS: response.elapsedUS
        )
    }
}
