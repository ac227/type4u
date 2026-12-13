import Foundation

/// In-memory completion state: trie + frequency table, plus query extraction.
public struct CompletionEngine {
    public private(set) var trie = Trie()
    public private(set) var frequency = FrequencyTable()

    public init() {}

    public mutating func insert(_ content: String, frequency: UInt32, language: String) {
        trie.insert(content)
        self.frequency.increment(content, language: language, frequency: frequency)
    }

    public mutating func remove(_ content: String) {
        trie.remove(content)
        frequency.remove(content)
    }

    // MARK: - Language detection

    public static func detectLanguage(_ input: String) -> Language {
        if input.isEmpty { return .mixed }

        var hasChinese = false
        var hasEnglish = false
        var hasCode = false

        for ch in input {
            if let scalar = ch.unicodeScalars.first,
               ("\u{4E00}"..."\u{9FFF}").contains(scalar) {
                hasChinese = true
            } else if ch.isASCII && ch.isLetter {
                hasEnglish = true
            } else if ch.isASCII && (ch.isNumber || "_{}<>()=;.".contains(ch)) {
                hasCode = true
            }
        }

        switch (hasChinese, hasEnglish || hasCode) {
        case (true, false):
            return .zh
        case (false, true) where hasCode:
            return .code
        case (false, true):
            return .en
        default:
            return .mixed
        }
    }

    /// Lower the prefix to the nearest word boundary so the trie can be queried.
    public static func extractQuery(_ input: String) -> String {
        if input.isEmpty { return "" }

        switch detectLanguage(input) {
        case .zh, .mixed:
            // For mixed content like "你好 zenmoban", pinyin tails should be
            // extracted as whole words, not split into individual graphemes.
            if let tail = wordTail(input),
               !tail.isEmpty,
               tail.allSatisfy({ $0.isASCII && $0.isLowercase }) {
                return tail
            }

            // Otherwise take the last few graphemes, never crossing a
            // whitespace/punctuation boundary.
            var start = input.endIndex
            var taken = 0
            var index = input.endIndex
            while index > input.startIndex, taken < 4 {
                let previous = input.index(before: index)
                let grapheme = input[previous]
                if isBoundary(grapheme) { break }
                start = previous
                index = previous
                taken += 1
            }
            return String(input[start...])

        case .en, .code:
            return wordTail(input) ?? input
        }
    }

    private static func wordTail(_ input: String) -> String? {
        let boundaries: Set<Character> = [
            " ", "\t", "\n", "\r", "\u{0B}", "\u{0C}",
            "(", ")", ",", ";",
        ]
        if let index = input.lastIndex(where: { boundaries.contains($0) }) {
            return String(input[input.index(after: index)...])
        }
        return input
    }

    private static func isBoundary(_ grapheme: Character) -> Bool {
        grapheme.unicodeScalars.allSatisfy { scalar in
            scalar.properties.isWhitespace
                || (scalar.isASCII
                    && !scalar.properties.isAlphabetic
                    && scalar.properties.numericType == nil)
        }
    }
}
