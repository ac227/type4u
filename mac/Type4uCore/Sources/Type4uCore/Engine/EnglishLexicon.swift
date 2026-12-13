import Foundation

/// Prefix search over the bundled English word-frequency list.
///
/// The list contains ~20k common English words plus a small supplement of
/// developer/brand terms, sorted at load time so a query only scans the
/// contiguous alphabetical range sharing its prefix.
public final class EnglishLexicon {
    public struct Match: Sendable {
        public let text: String
        public let count: Int64
    }

    /// Loaded once; an empty lexicon when the resource cannot be read.
    public static let shared = EnglishLexicon()

    private let words: [String]
    private let counts: [Int64]

    public init() {
        guard let url = CoreResources.url(forResource: "english-words", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: Int64].self, from: data),
              !raw.isEmpty else {
            self.words = []
            self.counts = []
            return
        }
        let sorted = raw.sorted { $0.key < $1.key }
        self.words = sorted.map(\.key)
        self.counts = sorted.map(\.value)
    }

    public var isEmpty: Bool {
        words.isEmpty
    }

    public var wordCount: Int {
        words.count
    }

    /// Up to `limit` words starting with `prefix`, most frequent first.
    public func prefixMatches(_ prefix: String, limit: Int) -> [Match] {
        guard limit > 0,
              prefix.count >= 2,
              prefix.allSatisfy({ $0.isASCII && $0.isLowercase }) else { return [] }

        // Lower bound: first word >= prefix in alphabetical order.
        var low = 0
        var high = words.count
        while low < high {
            let mid = (low + high) / 2
            if words[mid] < prefix {
                low = mid + 1
            } else {
                high = mid
            }
        }

        var best: [Match] = []
        best.reserveCapacity(limit)
        var index = low
        var scanned = 0
        while index < words.count, scanned < 5_000 {
            let word = words[index]
            guard word.hasPrefix(prefix) else { break }
            scanned += 1
            let match = Match(text: word, count: counts[index])
            index += 1

            if best.count < limit {
                best.append(match)
                best.sort(by: Self.moreFrequent)
            } else if let last = best.last, Self.moreFrequent(match, last) {
                best[limit - 1] = match
                best.sort(by: Self.moreFrequent)
            }
        }
        return best
    }

    private static func moreFrequent(_ lhs: Match, _ rhs: Match) -> Bool {
        if lhs.count != rhs.count { return lhs.count > rhs.count }
        return lhs.text < rhs.text
    }
}
