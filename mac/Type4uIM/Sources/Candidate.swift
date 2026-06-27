import Foundation
import AppKit

/// Shared candidate model, mirroring the Rust Candidate struct.
struct Candidate: Codable, Identifiable {
    let text: String
    let source: String   // "rule" | "learned" | "llm" | "manual" | "pinyin"
    let score: Float
    let frequency: Int64
    let consumed: String?  // pinyin prefix consumed by this candidate

    var id: String { text }

    var sourceLabel: String {
        switch source {
        case "rule": return "Rule"
        case "learned": return "Learned"
        case "llm": return "AI"
        case "manual": return "Manual"
        case "pinyin": return "Pinyin"
        default: return source
        }
    }

    var sourceColor: NSColor {
        switch source {
        case "rule": return NSColor.systemBlue
        case "learned": return NSColor.systemGreen
        case "llm": return NSColor.systemOrange
        case "manual": return NSColor.systemPurple
        case "pinyin": return NSColor.systemPink
        default: return NSColor.secondaryLabelColor
        }
    }

    var frequencyLabel: String {
        if frequency > 1 {
            return "×\(frequency)"
        }
        return ""
    }
}
