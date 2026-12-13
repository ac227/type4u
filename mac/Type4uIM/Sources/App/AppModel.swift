import Foundation
import Combine
import Type4uCore

/// Sections shown in the main window's sidebar.
enum MainSection: String, CaseIterable, Identifiable {
    case memory
    case phrases
    case llm
    case trial
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .memory: return "记忆"
        case .phrases: return "短语"
        case .llm: return "AI 配置"
        case .trial: return "试用"
        case .about: return "关于"
        }
    }

    var subtitle: String {
        switch self {
        case .memory: return "统计、历史与词库"
        case .phrases: return "自定义词条"
        case .llm: return "可选的重排增强"
        case .trial: return "在应用内体验候选"
        case .about: return "Type4u"
        }
    }

    var systemImage: String {
        switch self {
        case .memory: return "brain.head.profile"
        case .phrases: return "text.bubble"
        case .llm: return "sparkles"
        case .trial: return "keyboard"
        case .about: return "info.circle"
        }
    }
}

/// Shared observable state for the menu bar app and all SwiftUI panels.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var selection: MainSection = .memory
    @Published var status: String = "就绪"
    @Published var stats: MemoryStats?
    @Published var history: [HistoryRow] = []
    @Published var phrases: [Entry] = []
    @Published var isLoadingStats = false

    private let engine = EngineService.shared

    private init() {}

    // MARK: - Refresh

    func refreshStats() async {
        isLoadingStats = true
        defer { isLoadingStats = false }
        do {
            stats = try await engine.stats()
        } catch {
            status = "读取统计失败: \(error.localizedDescription)"
        }
    }

    func refreshHistory() async {
        do {
            history = try await engine.history(limit: 30)
        } catch {
            status = "读取历史失败: \(error.localizedDescription)"
        }
    }

    func refreshPhrases() async {
        do {
            phrases = try await engine.exportEntries()
        } catch {
            status = "读取短语失败: \(error.localizedDescription)"
        }
    }

    func refreshAll() async {
        await refreshStats()
        await refreshHistory()
        await refreshPhrases()
    }

    // MARK: - Memory actions

    func forget(_ content: String) async {
        do {
            _ = try await engine.forgetEntry(content)
            status = "已遗忘: \(content)"
            await refreshAll()
        } catch {
            status = "遗忘失败: \(error.localizedDescription)"
        }
    }

    func seedDemoDictionary() async {
        status = "正在植入演示词库…"
        do {
            let result = try await engine.seedDemoDictionary()
            status = "演示词库就绪（新增 \(result.inserted) 词，跳过 \(result.skipped)）"
            await refreshAll()
        } catch {
            status = "植入失败: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func importWords(_ words: [String], language: String = "mixed", source: String = "imported") async -> ImportResult? {
        guard !words.isEmpty else {
            status = "没有可导入的词条"
            return nil
        }
        do {
            let result = try await engine.importWords(words, language: language, source: source)
            status = "导入完成（新增 \(result.inserted)，跳过 \(result.skipped)）"
            await refreshAll()
            return result
        } catch {
            status = "导入失败: \(error.localizedDescription)"
            return nil
        }
    }

    func addPhrase(_ word: String, language: String) async {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let result = try await engine.importWords([trimmed], language: language, source: "manual")
            status = "添加成功（新增 \(result.inserted)）"
            await refreshPhrases()
            await refreshStats()
        } catch {
            status = "添加失败: \(error.localizedDescription)"
        }
    }

    func exportEntries() async -> [Entry] {
        do {
            return try await engine.exportEntries()
        } catch {
            status = "导出失败: \(error.localizedDescription)"
            return []
        }
    }

    // MARK: - LLM configuration

    func loadLLMConfig() async -> LLMConfig? {
        do {
            return try await engine.getLLMConfig()
        } catch {
            status = "读取 AI 配置失败: \(error.localizedDescription)"
            return nil
        }
    }

    func saveLLMConfig(_ config: LLMConfig) async {
        var normalized = config
        normalized.baseURL = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.timeoutMS = min(max(config.timeoutMS, 500), 30_000)

        do {
            try await engine.setLLMConfig(normalized)
            status = normalized.apiKey.isEmpty
                ? "LLM 配置已保存（API Key 为空，重排未启用）"
                : "LLM 配置已保存，重排已启用"
        } catch {
            status = "保存失败: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func testLLM(_ config: LLMConfig) async -> [String] {
        status = "正在测试 LLM 连接…"
        do {
            let suggestions = try await engine.probeLLM(config)
            if suggestions.isEmpty {
                status = "LLM 连接成功（未返回候选，请检查模型名）"
            } else {
                status = "LLM 连接成功，返回示例候选: \(suggestions.prefix(3).joined(separator: "、"))"
            }
            return suggestions
        } catch {
            status = "LLM 连接失败: \(error.localizedDescription)"
            return []
        }
    }
}
