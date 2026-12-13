import Foundation

/// Result of committing a candidate into an editable text buffer.
///
/// All offsets are UTF-16 units, matching `NSTextView` / `NSString` and the
/// JavaScript string indices used by the old web editor.
public struct AcceptanceResult: Sendable, Equatable {
    public let text: String
    public let caret: Int
    /// Number of UTF-16 units the candidate consumed from `query`.
    public let consumedLength: Int
    public let before: String
    public let leftover: String
    /// Up to 32 UTF-16 units immediately before the query (for feedback).
    public let context: String

    public init(
        text: String,
        caret: Int,
        consumedLength: Int,
        before: String,
        leftover: String,
        context: String
    ) {
        self.text = text
        self.caret = caret
        self.consumedLength = consumedLength
        self.before = before
        self.leftover = leftover
        self.context = context
    }
}

public enum CandidateAcceptance {
    /// Apply `candidate` to `text`, replacing the engine's `query` tail that
    /// ends at `caret`.
    ///
    /// A pinyin candidate may consume only part of the query ("nihao" → 你
    /// consumes "ni"); the unconsumed remainder is kept after the inserted
    /// text and the caret moves past it so typing can continue.
    public static func apply(
        text: String,
        caret: Int,
        query: String,
        candidate: Candidate
    ) -> AcceptanceResult {
        let ns = text as NSString
        let safeCaret = min(max(caret, 0), ns.length)
        let queryLength = query.utf16.count
        let queryStart = max(0, safeCaret - queryLength)

        let before = ns.substring(with: NSRange(location: 0, length: queryStart))
        let after = ns.substring(from: safeCaret)

        var consumedLength = queryLength
        if let consumed = candidate.consumed,
           !consumed.isEmpty,
           query.hasPrefix(consumed) {
            consumedLength = consumed.utf16.count
        }
        consumedLength = min(consumedLength, queryLength)

        let leftover = (query as NSString).substring(from: consumedLength)
        let contextStart = max(0, before.utf16.count - 32)
        let context = (before as NSString).substring(from: contextStart)

        let newText = before + candidate.text + leftover + after
        let newCaret = before.utf16.count
            + candidate.text.utf16.count
            + leftover.utf16.count

        return AcceptanceResult(
            text: newText,
            caret: newCaret,
            consumedLength: consumedLength,
            before: before,
            leftover: leftover,
            context: context
        )
    }
}
