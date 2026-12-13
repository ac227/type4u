import AppKit
import Type4uCore

/// Presentation helpers for the shared candidate model.
extension Candidate {
    var sourceLabel: String { source.label }
    var sourceColor: NSColor { source.color }

    var frequencyLabel: String {
        frequency > 1 ? "×\(frequency)" : ""
    }
}

extension CandidateSource {
    var label: String {
        switch self {
        case .rule: return "规则"
        case .learned: return "学过"
        case .llm: return "AI"
        case .manual: return "手动"
        case .pinyin: return "拼音"
        case .english: return "英文"
        }
    }

    var color: NSColor {
        switch self {
        case .rule: return .systemBlue
        case .learned: return .systemGreen
        case .llm: return .systemOrange
        case .manual: return .systemPurple
        case .pinyin: return .systemPink
        case .english: return .systemTeal
        }
    }
}
