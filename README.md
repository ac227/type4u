# Type4u — 带终身记忆的原生 macOS 输入法

一个**纯原生、单进程**的 macOS 输入法：InputMethodKit 输入法、补全引擎、菜单栏入口和设置窗口全部在同一个 `Type4uIM.app` 里。

没有 WebView，没有本地 HTTP 服务，没有 Rust/Node 工具链，也没有第二个常驻进程。

## 架构

```
~/Library/Input Methods/Type4uIM.app      ← 唯一安装物（显示名 Type4u）
├── IMKServer + InputController           按键、候选窗、上屏
├── Type4uCore (Swift Package)            Trie / 频率 / 拼音 / 候选管线 / SQLite / LLM
├── 菜单栏 NSStatusItem                   打开 Type4u、试用、设置、登录启动、退出
└── SwiftUI + AppKit 主窗口               记忆 / 短语 / AI 配置 / 试用 / 关于
```

- Bundle ID、`InputMethodConnectionName`、`TISInputSourceID` 保持不变（`com.type4u.inputmethod.IMK`），已添加过输入法的用户无需重新添加。
- 数据库路径不变：`~/Library/Application Support/com.type4u.inputmethod/type4u.db`，旧词库、历史和 LLM 配置直接可用。
- `LSUIElement = true`：无 Dock 图标，菜单栏是第一入口；窗口打开时正常激活。

## 核心特性

### 拼音引擎
- 完整拼音→汉字转换：高频常用字优先 + 全 CJK 基本区兜底（2 万+ 字）
- 多音节拼音**回溯切分**：`nihao` → `ni`+`hao`；`jianguo` → `jian`+`guo`
- 严格切分校验：`hello`、`function` 等英文单词不会被误当成拼音组出汉字
- 拼音首字母匹配：`nh` → 你好
- **拼音记忆库搜索**：即使词不在预置词库里，也能从记忆库匹配到真实词组
- 选中候选后**保留未消耗的拼音**，可连续输入（词组优先、单字只消耗首音节）

### 智能补全
- **Trie 前缀匹配**：亚毫秒级规则补全
- **Levenshtein 模糊匹配**：距离预算随查询长度缩放，不误伤短查询
- **频率排序**：高频词优先展示
- 多语言支持：中文、英文、代码混合识别

### 终身记忆
- SQLite 本地存储，WAL 模式
- 自动记录词频、输入历史与候选反馈
- 候选被接受后即时更新内存引擎，无需重启
- 导入导出词库（导出的 JSON 可直接再导入）

### 可选 LLM 增强
- 接入 OpenAI 兼容接口（OpenAI / Claude 网关 / 硅基流动 / Ollama / vLLM…）
- 完全可选，配置 API Key 后才启用；保存即热切换
- 配置持久化到本地 SQLite；「测试连接」发起真实探测请求
- 重排异步执行、带超时，LLM 慢或挂掉不影响正常出词

### 原生界面
- 菜单栏常驻：打开记忆面板、试用编辑器、设置、登录启动开关、退出
- 记忆面板：统计卡、Top 10 高频（可遗忘）、最近 30 次输入、植入演示词库
- 短语管理：语言标签、添加、搜索、删除
- AI 配置：地址、Key、模型、超时、测试连接、保存即生效
- 试用编辑器：与应用内候选、上屏、记忆更新使用同一套代码路径
- 导入 / 导出：`.txt`（空白分隔）、`.csv`、`.json`（字符串数组、`{words:[…]}` 或本应用导出的 Entry 数组）

## 技术栈

| 层 | 技术 |
|----|------|
| 输入法 | Swift + InputMethodKit（IMKSwift） |
| 引擎 | Swift：Trie、频率表、拼音索引、候选管线 |
| 存储 | SQLite（系统 `SQLite3` C API） |
| 界面 | SwiftUI + AppKit（NSStatusItem / NSTextView） |
| 并发 | `actor EngineService` + `@MainActor` UI |
| 构建 | Swift Package Manager（无需 Xcode） |

## 构建与安装

要求：macOS 13+、Command Line Tools（`xcode-select --install`）。不需要完整 Xcode。
首次构建会从 GitHub 拉取 IMKSwift 依赖。

```bash
./build-mac.sh release     # SwiftPM 构建 + 组装 out/Type4uIM.app + ad-hoc 签名
./install-mac.sh           # 安装到 ~/Library/Input Methods/ 并启动
```

手动安装：

```bash
cp -R out/Type4uIM.app ~/Library/Input\ Methods/
open ~/Library/Input\ Methods/Type4uIM.app
```

然后在 **系统设置 → 键盘 → 文字输入 → 输入法 → 编辑… → “+” → 简体中文** 中添加 **Type4u**。
如果列表里没有，注销并重新登录后再试。

📖 完整按键说明、菜单栏功能与故障排查见 [docs/macos-usage.md](docs/macos-usage.md)。

## 开发

```bash
# 构建 app
swift build --package-path mac/Type4uIM

# 引擎 / 记忆层测试（自定义可执行测试，无需 XCTest）
swift run --package-path mac/Type4uCore Type4uCoreTests

# 直接打开某个面板（开发调试）
out/Type4uIM.app/Contents/MacOS/Type4uIM --section=trial
```

> 当前机器只有 Command Line Tools，没有 Xcode，因此：
> - 测试使用自定义的可执行测试 harness，而不是 XCTest / Swift Testing；
> - 界面有意不使用 `@State`（它的宏插件只随 Xcode 提供），视图内状态放在小型 `ObservableObject` 中。
> 用完整 Xcode 构建时这些限制都不影响功能。

## 目录结构

```
Type4u/
├── mac/
│   ├── Type4uCore/                 # 纯 Swift Package，可独立测试
│   │   ├── Sources/Type4uCore/
│   │   │   ├── Models.swift
│   │   │   ├── EngineService.swift     # actor 门面
│   │   │   ├── Engine/                 # Trie / 频率 / 拼音 / 候选管线 / LLM
│   │   │   ├── Memory/MemoryStore.swift
│   │   │   └── Resources/              # pinyin-index.json / schema.sql
│   │   └── Tests/Type4uCoreTests/
│   └── Type4uIM/
│       ├── Package.swift
│       ├── Sources/
│       │   ├── main.swift              # 引擎 → IMKServer → NSApplication
│       │   ├── App/                    # AppDelegate / AppModel / 主窗口
│       │   ├── IMK/                    # InputController / 候选展示
│       │   └── UI/                     # SwiftUI 面板 + 试用编辑器 + 导入导出
│       └── Resources/                  # Info.plist / AppIcon / 本地化
├── docs/macos-usage.md
├── build-mac.sh
└── install-mac.sh
```

## 候选词评分机制

| 来源 | 分数范围 | 说明 |
|------|---------|------|
| 记忆库拼音匹配 | 0.85–1.0 | 真实词组，拼音完全匹配（可升级已有候选） |
| LLM 重排 | ≤0.95 | 可选；按 LLM 顺序加权/追加 |
| 拼音引擎词组 | 0.85 | 音节切分自动组合的词组 |
| Trie 规则匹配 | 0.50–0.80 | 前缀匹配 + 频率加权 |
| 长期记忆匹配 | 0.70–0.80 | 记忆库前缀匹配 |
| 拼音引擎单字 | 0.75 | 单音节拼音对应的字 |
| Levenshtein 模糊 | 0.30× | 拼写纠错兜底 |

同一查询下的**历史反馈**会微调分数：被接受过的候选获得 +0.1 以内的加权。

## 路线图

- ✅ 终身记忆（SQLite + 频率学习 + 反馈重排）
- ✅ 拼音引擎（回溯切分 + 全 CJK 兜底 + 记忆库搜索）
- ✅ 原生 macOS 单进程输入法（IMK + SwiftUI）
- ✅ LLM 热切换与真实连接测试
- 🔲 Windows TSF / Linux IBus
- 🔲 上下文感知补全
- 🔲 本地 LLM 推理

## 隐私

所有输入历史、词库、LLM 配置全部存储在本机 SQLite 数据库中，永不外传。
LLM 增强为可选项，只有用户主动配置 API Key 后才会向配置的接口发起请求。
