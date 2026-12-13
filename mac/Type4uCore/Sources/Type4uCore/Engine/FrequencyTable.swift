import Foundation

public struct FrequencyEntry {
    public var frequency: UInt32
    public var language: String
}

/// Frequency table with Levenshtein-distance based "did you mean?" suggestions.
public final class FrequencyTable {
    private var entries: [String: FrequencyEntry] = [:]

    public init() {}

    public func increment(_ content: String, language: String, frequency: UInt32) {
        if var entry = entries[content] {
            entry.frequency = entry.frequency &+ max(frequency, 1)
            entries[content] = entry
        } else {
            entries[content] = FrequencyEntry(
                frequency: max(frequency, 1),
                language: language
            )
        }
    }

    public func get(_ content: String) -> FrequencyEntry? {
        entries[content]
    }

    public func remove(_ content: String) {
        entries.removeValue(forKey: content)
    }

    public static func levenshtein(_ a: String, _ b: String) -> Int {
        let a = Array(a)
        let b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }

        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)

        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + cost
                )
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// Entries whose Levenshtein distance to `query` is minimal (≤ `maxDistance`).
    public func fuzzyMatches(
        _ query: String,
        maxDistance: Int,
        limit: Int
    ) -> [(String, Int)] {
        var scored: [(String, Int)] = entries.keys.compactMap { key in
            let distance = Self.levenshtein(key, query)
            return distance <= maxDistance ? (key, distance) : nil
        }
        scored.sort { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            return lhs.0 < rhs.0
        }
        if scored.count > limit {
            scored.removeSubrange(limit...)
        }
        return scored
    }
}
