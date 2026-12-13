import SwiftUI
import Type4uCore

struct StatCard: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(Color.accentColor)
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }
}

struct SourceBadge: View {
    let source: CandidateSource

    var body: some View {
        Text(source.label)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(Color(nsColor: source.color).opacity(0.16))
            )
            .foregroundStyle(Color(nsColor: source.color))
    }
}

struct LanguageBadge: View {
    let language: String

    var body: some View {
        Text(languageLabel(language))
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
            .foregroundStyle(.secondary)
    }
}

struct EmptyHint: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.vertical, 8)
    }
}

func languageLabel(_ raw: String) -> String {
    switch raw {
    case "zh": return "中文"
    case "en": return "英文"
    case "code": return "代码"
    case "mixed": return "混合"
    default: return raw
    }
}

func queryLanguage(_ query: String) -> String {
    guard !query.isEmpty else { return "—" }
    if query.range(of: "[\\u4e00-\\u9fff]", options: .regularExpression) != nil {
        return "中文"
    }
    let hasLetter = query.range(of: "[A-Za-z]", options: .regularExpression) != nil
    let hasCode = query.range(of: "[(){}=;]", options: .regularExpression) != nil
    if hasLetter && hasCode { return "代码" }
    if hasLetter { return "英文" }
    return "混合"
}

func formattedTime(_ timestamp: Int64) -> String {
    let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
    return TimeFormat.formatter.string(from: date)
}

private enum TimeFormat {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
