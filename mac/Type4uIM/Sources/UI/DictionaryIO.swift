import Foundation
import SwiftUI
import UniformTypeIdentifiers
import Type4uCore

enum DictionaryIOError: LocalizedError {
    case unsupportedJSON
    case unreadableText

    var errorDescription: String? {
        switch self {
        case .unsupportedJSON:
            return "JSON 结构无法识别（支持字符串数组、{words:[…]} 或导出的 Entry 数组）"
        case .unreadableText:
            return "文件不是有效的 UTF-8 文本"
        }
    }
}

/// Reading rules mirror the old web UI exactly:
/// - JSON: string array, `{ "words": [...] }`, or exported Entry objects
///   (their `content` field).
/// - CSV: split on commas or newlines.
/// - TXT: split on any whitespace.
enum DictionaryIO {
    static func parse(data: Data, filename: String) throws -> [String] {
        let name = filename.lowercased()

        if name.hasSuffix(".json") {
            let root = try JSONSerialization.jsonObject(with: data)
            let list: [Any]
            if let array = root as? [Any] {
                list = array
            } else if let object = root as? [String: Any], let words = object["words"] as? [Any] {
                list = words
            } else {
                throw DictionaryIOError.unsupportedJSON
            }

            return list.compactMap { item -> String? in
                if let text = item as? String { return text }
                if let object = item as? [String: Any], let content = object["content"] {
                    return String(describing: content)
                }
                return nil
            }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        }

        guard let text = String(data: data, encoding: .utf8) else {
            throw DictionaryIOError.unreadableText
        }

        if name.hasSuffix(".csv") {
            return text
                .split(whereSeparator: { $0 == "," || $0 == "\n" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }

        return text
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    static func export(_ entries: [Entry]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(entries)) ?? Data("[]".utf8)
    }
}

struct DictionaryDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data = Data("[]".utf8)) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
