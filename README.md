# Type4u — 带终身记忆的智能输入法

跨平台桌面输入法：本地终身记忆 + 拼音引擎 + Trie/频率规则补全 + 可选 LLM 增强。

## 架构

```
┌─────────────────────────────────────────────────────────────────┐
│  macOS 系统                                                      │
│                                                                 │
│  ┌──────────────────────┐    HTTP (127.0.0.1:18765)            │
│  │  Type4uIM.app (Swift)│◄──────────────────────────┐         │
│  │  IMK 输入法           │                           │         │
│  │  - 按键处理           │   GET /candidates          │         │
│  │  - 候选窗管理         │   POST /record             │         │
│  │  - 文本提交           │                            │         │
│  └──────┬───────────────┘                            │         │
│         │ 使用系统 IMK 协议                           │         │
│  ┌──────▼───────────────┐                            │         │
│  │  任意 macOS 应用     │                            │         │
│  └──────────────────────┘                            │         │
│                                                                 │
│  ┌──────────────────────────────────────────────────┐         │
│  │  Type4u.app (Tauri 2 + Rust)                     │         │
│  │                                                   │         │
│  │  ┌─────────────────┐   ┌─────────────────────────┐│         │
│  │  │  Svelte 5 界面   │   │  Rust 后端               ││         │
│  │  │  (WebView)       │   │                         ││         │
│  │  │  - 编辑器        │   │  ┌───────────────────┐  ││         │
│  │  │  - 候选窗        │◄──┼──┤ Tauri IPC 命令     │  ││         │
│  │  │  - 记忆面板      │   │  └───────┬───────────┘  ││         │
│  │  │  - LLM 配置      │   │          │              ││         │
│  │  └─────────────────┘   │  ┌───────▼───────────┐  ││         │
│  │                        │  │ 补全引擎              ││─────►
│  │                        │  │ ├─ Trie 前缀匹配    ││  HTTP
│  │                        │  │ ├─ 频率表+模糊匹配  ││  Server
│  │                        │  │ ├─ 拼音引擎         ││  (:18765)
│  │                        │  │ ├─ LLM 重排(可选)   ││         │
│  │                        │  │ └─ 候选评分排序     ││         │
│  │                        │  └───────────────────┘  ││         │
│  │                        │                         ││         │
│  │                        │  ┌───────────────────┐  ││         │
│  │                        │  │ 终身记忆 (SQLite)  │  ││         │
│  │                        │  │ ├─ 词条表          │  ││         │
│  │                        │  │ ├─ 输入历史        │  ││         │
│  │                        │  │ └─ 候选反馈        │  ││         │
│  │                        │  └───────────────────┘  ││         │
│  │                        └─────────────────────────┘│         │
│  └──────────────────────────────────────────────────┘         │
└─────────────────────────────────────────────────────────────────┘
```

## 核心特性

### 拼音引擎
- 完整拼音→汉字转换：高频常用字优先 + 全 CJK 基本区兜底（2 万+ 字全覆盖，任何字都能打出）
- 多音节拼音**回溯切分**：`nihao` → `ni`+`hao`；`jianguo` → `jian`+`guo`（贪心失败自动回溯）
- 严格切分校验：`hello`、`function` 等英文单词不会被误当拼音组出汉字
- 拼音首字母匹配：`nh` → 你好
- **拼音记忆库搜索**：输入拼音即使词不在预置词库里，也能从记忆库匹配到真实词组
- 选中候选词后**保留未消耗的拼音**，可连续输入（词组优先、单字只消耗首音节）

### 智能补全
- **Trie 前缀匹配**：亚毫秒级规则补全
- **Levenshtein 模糊匹配**：自动纠正拼写错误（距离预算随查询长度缩放，不误伤短查询）
- **频率排序**：高频词优先展示
- 多语言支持：中文、英文、代码混合识别

### 终身记忆
- SQLite 本地存储，WAL 模式高性能读写
- 自动记录每个词的输入频率和使用反馈
- 候选词被接受后自动更新频率和补全权重（内存引擎即时同步，无需重启）
- **候选反馈参与重排**：同一查询下被接受过的词获得加权
- 支持导入导出词库（导出的 JSON 可直接再导入）

### 可选 LLM 增强
- 接入 OpenAI 兼容 API 进行候选词重排（OpenAI / Claude 网关 / Ollama / vLLM…）
- 完全可选，配置 API Key 后才启用；**运行时热切换**，保存即生效
- 配置持久化到本地 SQLite，重启自动恢复；「测试连接」发起真实探测请求
- 重排在锁外执行、带超时上限，LLM 慢或挂掉不影响正常出词

### macOS 系统级输入法
- 基于 IMK（Input Method Kit）实现
- 可在任意 macOS 应用中激活使用
- 候选窗口支持键盘数字键选择
- Swift 层通过 HTTP 与 Rust 引擎通信

## 技术栈

| 层 | 技术 |
|----|------|
| 桌面框架 | Tauri 2 |
| 后端 | Rust (tokio, rusqlite, reqwest, tiny_http) |
| 前端 | Svelte 5 + TypeScript + Vite |
| 数据库 | SQLite (rusqlite bundled) |
| 拼音 | pinyin crate + 自建音节索引 |
| 输入法 | Swift + IMKSwift (macOS) |
| 通信 | Tauri IPC (设置界面) + HTTP (输入法) |

## 快速开始

### 开发模式（设置界面）

```bash
# 安装依赖
pnpm install

# 启动开发服务器 + Tauri 窗口
pnpm tauri dev
```

### 构建 macOS 完整包（含系统输入法）

```bash
# 一键构建：Swift IMK → Tauri → 注入 IMK 到 Bundle
./build-mac.sh release
```

构建产物在 `out/Type4u.app`。

### 安装系统输入法

```bash
# 一键安装（自动构建 + 拷贝到 ~/Library/Input Methods + 刷新注册）
./install-mac.sh
```

或手动安装：

```bash
cp -R out/Type4u.app/Contents/Resources/Type4uIM.app ~/Library/Input\ Methods/
killall SystemUIServer   # 找不到输入法时注销重登
```

然后在 **系统设置 → 键盘 → 文字输入 → 输入法 → 编辑… → “+” → 简体中文** 中添加 **Type4u**，
并启动补全引擎 `open out/Type4u.app`（输入法的候选词由它提供，需保持运行）。

📖 **完整的安装、按键说明与故障排查见 [docs/macos-usage.md](docs/macos-usage.md)。**

## 目录结构

```
Type4u/
├── src/                          # Svelte 5 前端
│   ├── main.ts                   # 入口
│   ├── App.svelte                # 根组件（编辑器 + 候选窗 + 记忆面板）
│   ├── app.css                   # 全局样式
│   ├── app.d.ts                  # TypeScript 声明
│   └── lib/
│       ├── api.ts                # Tauri IPC 封装
│       ├── stores.ts             # Svelte 响应式状态
│       ├── types.ts              # 共享类型定义
│       ├── CandidateOverlay.svelte  # 候选词浮层
│       ├── MemoryPanel.svelte    # 右侧记忆面板
│       ├── LlmConfigPanel.svelte # LLM API 配置
│       └── PhraseManager.svelte  # 自定义词组管理
│
├── src-tauri/                    # Rust 后端
│   ├── src/
│   │   ├── main.rs               # 二进制入口
│   │   ├── lib.rs                # 应用启动：SQLite/Trie/HTTP 服务初始化
│   │   ├── candidates.rs         # 共享候选生成管线（IPC 与 HTTP 共用）+ LLM 重排
│   │   ├── engine/
│   │   │   ├── mod.rs            # 补全引擎：语言检测、查询提取、LLM 热切换
│   │   │   ├── trie.rs           # 前缀 Trie（支持删除）
│   │   │   ├── frequency.rs      # 频率表 + Levenshtein 模糊匹配
│   │   │   └── llm.rs            # OpenAI 兼容 LLM 重排
│   │   ├── memory/
│   │   │   ├── mod.rs            # 重导出
│   │   │   ├── db.rs             # SQLite 记忆服务 + 配置 KV
│   │   │   └── schema.sql        # 数据库建表语句
│   │   ├── pinyin.rs             # 拼音→中文评分（tokenize + score）
│   │   ├── pinyin_engine.rs      # 拼音引擎（高频字索引 + 回溯音节切分 + 全 CJK 兜底）
│   │   ├── http_server.rs        # HTTP API 服务（供 IMK 层调用）
│   │   └── ipc/
│   │       ├── mod.rs
│   │       └── commands.rs       # Tauri IPC 命令处理
│   ├── examples/
│   │   └── http_smoke.rs         # 无 GUI 冒烟：内存库 + 真实 HTTP 服务
│   ├── Cargo.toml
│   └── tauri.conf.json
│
├── mac/Type4uIM/                 # macOS 系统输入法（Swift + IMKSwift）
│   └── Sources/
│       ├── main.swift            # IMKServer 入口
│       ├── InputController.swift # IMK 输入控制器
│       ├── Candidate.swift       # 候选词模型
│       └── HttpClient.swift      # HTTP 客户端（→ Rust 引擎）
│
├── docs/
│   └── macos-usage.md            # macOS 安装、按键说明与故障排查
├── build-mac.sh                  # macOS 完整构建脚本
├── install-mac.sh                # 一键安装输入法到当前用户
├── package.json
├── tsconfig.json
├── svelte.config.js
└── vite.config.ts
```

## 候选词评分机制

候选词按以下优先级排序（分数越高越靠前）：

| 来源 | 分数范围 | 说明 |
|------|---------|------|
| 记忆库拼音匹配 | 0.85–1.0 | 真实词组，拼音完全匹配（可升级已有候选的分数） |
| LLM 重排 | ≤0.95 | 可选；按 LLM 给出的顺序加权/追加 |
| Trie 规则匹配 | 0.50–0.80 | 前缀匹配 + 频率加权（封顶 0.80） |
| 拼音引擎词组 | 0.85 | 音节切分自动组合的词组 |
| 长期记忆匹配 | 0.70–0.80 | 记忆库前缀匹配（封顶 0.80） |
| 拼音引擎单字 | 0.75 | 单音节拼音对应的字 |
| Levenshtein 模糊 | 0.30× | 拼写纠错兜底（距离随查询长度缩放） |

在此基础上，同一查询下的**历史反馈**会微调分数：被接受过的候选 +0.1 以内的加权。

## 路线图

- ✅ MVP Demo（Tauri Webview 候选窗）
- ✅ 终身记忆（SQLite 存储 + 频率学习 + 反馈重排）
- ✅ 拼音引擎（高频字索引 + 回溯音节切分 + 全 CJK 兜底 + 记忆库搜索）
- ✅ macOS IMK 输入法（系统级输入）
- ✅ LLM 热切换（运行时更换 API 配置，持久化 + 真实连接测试）
- 🔲 Windows TSF / Linux IBus 支持
- 🔲 上下文感知补全
- 🔲 本地 LLM 推理

## 隐私

所有输入历史、词库、LLM 配置全部存储在本机 SQLite 数据库中，**永不外传**。LLM 增强为可选项，需要用户在设置中主动配置 API Key 才会启用。
