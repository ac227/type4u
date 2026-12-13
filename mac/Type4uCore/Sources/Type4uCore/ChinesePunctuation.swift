import Foundation

/// Maps half-width punctuation typed in Chinese mode to its full-width form.
///
/// The mapping is deliberately conservative: punctuation that has an obvious
/// Chinese counterpart is converted, while symbols macOS users expect to stay
/// ASCII (`/`, `@`, `#`, `%`, `&`, `*`, `+`, `=`, `_`, `|`, backtick) pass
/// through untouched.
public struct ChinesePunctuation {
    private var nextSingleQuoteIsOpening = true
    private var nextDoubleQuoteIsOpening = true

    public init() {}

    /// Returns the full-width replacement for `input`, or nil when the
    /// character should be handled as ordinary ASCII.
    public mutating func map(_ input: String) -> String? {
        guard input.count == 1, let character = input.first else { return nil }
        switch character {
        case ",": return "，"
        case ".": return "。"
        case "?": return "？"
        case "!": return "！"
        case ":": return "："
        case ";": return "；"
        case "(": return "（"
        case ")": return "）"
        case "<": return "《"
        case ">": return "》"
        case "[": return "【"
        case "]": return "】"
        case "\\": return "、"
        case "~": return "～"
        case "'":
            defer { nextSingleQuoteIsOpening.toggle() }
            return nextSingleQuoteIsOpening ? "‘" : "’"
        case "\"":
            defer { nextDoubleQuoteIsOpening.toggle() }
            return nextDoubleQuoteIsOpening ? "“" : "”"
        default:
            return nil
        }
    }

    /// A new input session starts with opening quotes again.
    public mutating func reset() {
        nextSingleQuoteIsOpening = true
        nextDoubleQuoteIsOpening = true
    }
}
