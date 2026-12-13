import SwiftUI
import UniformTypeIdentifiers
import Type4uCore

private final class MemoryViewState: ObservableObject {
    @Published var showImporter = false
    @Published var showExporter = false
    @Published var exportDocument = DictionaryDocument()
    @Published var exportFilename = "type4u-dictionary.json"
}

struct MemoryView: View {
    @EnvironmentObject private var model: AppModel

    // NOTE: `@State` expands to a macro whose plugin ships only with Xcode.
    // This toolchain has Command Line Tools only, so view-local state lives
    // in a small ObservableObject instead.
    @StateObject private var ui = MemoryViewState()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header

                if let stats = model.stats {
                    HStack(spacing: 12) {
                        StatCard(value: "\(stats.totalEntries)", label: "总词条")
                        StatCard(value: "\(stats.todayInputs)", label: "今日输入")
                        StatCard(value: "\(stats.totalInputs)", label: "累计输入")
                    }

                    topWordsSection(stats.topWords)
                    historySection
                } else {
                    ProgressView("加载中…")
                        .frame(maxWidth: .infinity, minHeight: 160)
                }

                actionRow
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task { await model.refreshAll() }
        .fileImporter(
            isPresented: $ui.showImporter,
            allowedContentTypes: [.json, .commaSeparatedText, .plainText],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .fileExporter(
            isPresented: $ui.showExporter,
            document: ui.exportDocument,
            contentType: .json,
            defaultFilename: ui.exportFilename
        ) { result in
            switch result {
            case .success(let url):
                model.status = "已导出到 \(url.lastPathComponent)"
            case .failure(let error):
                model.status = "导出失败: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("记忆面板")
                    .font(.title2.bold())
                Text("所有上屏记录与词频都保存在本机 SQLite，不上传任何数据。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await model.seedDemoDictionary() }
            } label: {
                Label("植入演示词库", systemImage: "shippingbox")
            }
            .controlSize(.large)
        }
    }

    private func topWordsSection(_ words: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Top 10 高频")

            if words.isEmpty {
                EmptyHint(text: "还没有数据。切换到「试用」或直接在任意应用里输入试试。")
            } else {
                VStack(spacing: 4) {
                    ForEach(Array(words.enumerated()), id: \.element.id) { index, entry in
                        HStack(spacing: 10) {
                            Text("\(index + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .frame(width: 18, alignment: .trailing)
                            Text(entry.content)
                                .font(.system(size: 13))
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text("×\(entry.frequency)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            LanguageBadge(language: entry.language)
                            Button {
                                Task { await model.forget(entry.content) }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .help("遗忘「\(entry.content)」")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        )
                    }
                }
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("最近 30 次输入")

            if model.history.isEmpty {
                EmptyHint(text: "还没有输入历史。")
            } else {
                VStack(spacing: 2) {
                    ForEach(model.history) { row in
                        HStack(spacing: 8) {
                            Text(formattedTime(row.timestamp))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .frame(width: 58, alignment: .leading)
                            Text(row.typed ?? "")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text("→")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                            Text(row.chosen ?? "")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                ui.showImporter = true
            } label: {
                Label("导入词库", systemImage: "square.and.arrow.down")
            }
            Button {
                Task { await prepareExport() }
            } label: {
                Label("导出词库", systemImage: "square.and.arrow.up")
            }
            Spacer()
            Button {
                Task { await model.refreshAll() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
        }
        .controlSize(.large)
        .padding(.top, 8)
        .overlay(alignment: .top) {
            Divider().offset(y: -8)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .tracking(0.5)
            .foregroundStyle(.secondary)
    }

    // MARK: - Import / export

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                let words = try DictionaryIO.parse(data: data, filename: url.lastPathComponent)
                Task { await model.importWords(words) }
            } catch {
                model.status = "导入失败: \(error.localizedDescription)"
            }
        case .failure(let error):
            model.status = "导入失败: \(error.localizedDescription)"
        }
    }

    private func prepareExport() async {
        let entries = await model.exportEntries()
        ui.exportDocument = DictionaryDocument(data: DictionaryIO.export(entries))
        let stamp = Int(Date().timeIntervalSince1970)
        ui.exportFilename = "type4u-dictionary-\(stamp).json"
        ui.showExporter = true
        if !entries.isEmpty {
            model.status = "准备导出 \(entries.count) 条词条"
        }
    }
}
