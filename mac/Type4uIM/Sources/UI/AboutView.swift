import AppKit
import SwiftUI
import Type4uCore

struct AboutView: View {
    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    private var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    private var databasePath: String {
        EngineService.shared.databasePath
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                icon
                Text("Type4u")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text("带终身记忆的智能输入法")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Text("版本 \(version)（build \(build)）")
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                Divider()
                    .frame(maxWidth: 420)
                    .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 10) {
                    feature("bolt.fill", "规则引擎", "Trie 前缀匹配 + 频率表 + 拼音反查，输入即出候选。")
                    feature("brain", "终身记忆", "每次上屏都会更新本机 SQLite 中的词频与历史。")
                    feature("sparkles", "可选 AI 重排", "支持任意 OpenAI 兼容接口；不配置时完全离线。")
                    feature("lock.shield", "单进程 · 本地优先", "没有 WebView、没有本地 HTTP 服务、没有第二个常驻进程。")
                }
                .frame(maxWidth: 480, alignment: .leading)

                VStack(alignment: .leading, spacing: 6) {
                    Text("数据库")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(databasePath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .padding(12)
                .frame(maxWidth: 480, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )

                HStack(spacing: 10) {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([
                            URL(fileURLWithPath: databasePath)
                        ])
                    } label: {
                        Label("打开数据目录", systemImage: "folder")
                    }
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(databasePath, forType: .string)
                    } label: {
                        Label("拷贝路径", systemImage: "doc.on.doc")
                    }
                }
                .padding(.top, 4)

                Text("在「系统设置 → 键盘 → 输入法」中添加 Type4u 即可开始使用。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 6)
            }
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var icon: some View {
        Group {
            if let image = NSApp.applicationIconImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "keyboard")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.accentColor)
                    .padding(12)
            }
        }
        .frame(width: 96, height: 96)
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(Color.accentColor)
                .frame(width: 22, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
