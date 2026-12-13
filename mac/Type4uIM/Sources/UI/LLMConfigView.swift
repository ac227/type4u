import SwiftUI
import Type4uCore

private final class LLMConfigState: ObservableObject {
    @Published var config = LLMConfig.default
    @Published var loaded = false
    @Published var testing = false
}

struct LLMConfigView: View {
    @EnvironmentObject private var model: AppModel

    @StateObject private var ui = LLMConfigState()

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("启用可选的 AI 候选重排")
                        .font(.headline)
                    Text("支持 OpenAI 及兼容接口（Claude 网关、硅基流动、Ollama、vLLM 等）。不填写 API Key 时只使用规则引擎与终身记忆，所有请求都在本机发起。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }

            Section {
                TextField("API 地址", text: $ui.config.baseURL, prompt: Text("https://api.openai.com/v1"))
                SecureField("API Key", text: $ui.config.apiKey, prompt: Text("sk-…"))
                TextField("模型", text: $ui.config.model, prompt: Text("gpt-4o-mini"))
                LabeledContent("超时 (ms)") {
                    TextField("超时", value: $ui.config.timeoutMS, format: .number)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                }
            } header: {
                Text("接口")
            } footer: {
                Text("超时范围 500–30000 ms。输入法会在每次查询时等待最长时间，超时则回退到本地排序。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button {
                        runTest()
                    } label: {
                        if ui.testing {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("测试中…")
                            }
                        } else {
                            Label("测试连接", systemImage: "network")
                        }
                    }
                    .disabled(ui.testing || ui.config.apiKey.isEmpty)

                    Spacer()

                    Button {
                        let snapshot = ui.config
                        Task { await model.saveLLMConfig(snapshot) }
                    } label: {
                        Label("保存配置", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .formStyle(.grouped)
        .task {
            guard !ui.loaded else { return }
            ui.loaded = true
            if let stored = await model.loadLLMConfig() {
                ui.config = stored
            }
        }
    }

    private func runTest() {
        ui.testing = true
        let snapshot = ui.config
        Task {
            _ = await model.testLLM(snapshot)
            ui.testing = false
        }
    }
}
