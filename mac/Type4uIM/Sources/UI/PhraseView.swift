import SwiftUI
import Type4uCore

private final class PhraseViewState: ObservableObject {
    @Published var newPhrase = ""
    @Published var language = "mixed"
    @Published var search = ""
}

struct PhraseView: View {
    @EnvironmentObject private var model: AppModel

    @StateObject private var ui = PhraseViewState()

    private let languages: [(value: String, label: String)] = [
        ("zh", "中文"),
        ("en", "英文"),
        ("code", "代码"),
        ("mixed", "混合"),
    ]

    private var filtered: [Entry] {
        let trimmed = ui.search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return model.phrases }
        return model.phrases.filter { $0.content.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                HStack(spacing: 8) {
                    TextField("输入新短语…", text: $ui.newPhrase)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addPhrase)
                    Picker("", selection: $ui.language) {
                        ForEach(languages, id: \.value) { item in
                            Text(item.label).tag(item.value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 88)
                    Button("添加", action: addPhrase)
                        .buttonStyle(.borderedProminent)
                        .disabled(ui.newPhrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if model.phrases.count > 10 {
                    TextField("搜索短语…", text: $ui.search)
                        .textFieldStyle(.roundedBorder)
                }

                if filtered.isEmpty {
                    EmptyHint(
                        text: model.phrases.isEmpty
                            ? "还没有自定义短语。添加的词会立即出现在候选里。"
                            : "没有找到匹配的结果。"
                    )
                } else {
                    LazyVStack(spacing: 3) {
                        ForEach(filtered) { phrase in
                            HStack(spacing: 8) {
                                Text(phrase.content)
                                    .font(.system(size: 13))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                LanguageBadge(language: phrase.language)
                                if phrase.frequency > 1 {
                                    Text("×\(phrase.frequency)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(Color.accentColor)
                                }
                                Button {
                                    Task { await model.forget(phrase.content) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                                .help("删除「\(phrase.content)」")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                            )
                        }
                    }
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task { await model.refreshPhrases() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("自定义短语")
                    .font(.title2.bold())
                Text("手动添加的固定词条，与学到的词一样参与候选排序。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(model.phrases.count) 条")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    private func addPhrase() {
        let word = ui.newPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        ui.newPhrase = ""
        Task { await model.addPhrase(word, language: ui.language) }
    }
}
