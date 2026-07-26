# Type4u 在 macOS 上的安装与使用指南

Type4u 由两部分组成，**两者都装好才能正常打字**：

| 组件 | 作用 | 位置 |
|------|------|------|
| `Type4uIM.app` | 系统级输入法（IMK），负责接收按键、显示候选窗 | `~/Library/Input Methods/` |
| `Type4u.app` | 补全引擎 + 设置界面（Tauri），在 `127.0.0.1:18765` 提供候选词 | 任意位置，如 `/Applications` |

输入法本身不做任何计算——每一次按键它都去问本机的引擎。**引擎没在运行时，输入法只会显示你输入的拼音字母，不出候选词。**

好在你通常不用操心这一点：`install-mac.sh` 会把引擎装到 `/Applications` 并启动；之后每次**切换到 Type4u 输入法时，若引擎未运行会被自动拉起**（后台启动，不抢焦点）。

---

## 一、安装

### 方式 A：一键脚本（推荐）

```bash
./install-mac.sh
```

脚本会自动完成：构建（如需要）→ 引擎装入 `/Applications`（不可写则 `~/Applications`）并后台启动 → `Type4uIM.app` 拷入 `~/Library/Input Methods/` → 刷新输入法注册。

### 方式 B：手动安装

```bash
# 1. 构建（产物在 out/Type4u.app）
./build-mac.sh release

# 2. 安装输入法组件
cp -R out/Type4u.app/Contents/Resources/Type4uIM.app ~/Library/Input\ Methods/

# 3. 刷新（或直接注销重新登录）
killall SystemUIServer
```

### 在系统设置中添加输入法（只需一次）

1. 打开 **系统设置 → 键盘 → 文字输入 → 输入法 → 编辑…**
2. 点左下角 **“+”**
3. 在左侧选 **简体中文**，找到 **Type4u**，点 **添加**

> 如果列表里找不到 Type4u：**注销并重新登录**（macOS 对新装输入法的注册经常要到下次登录才生效），再回到这一步。

### 补全引擎

一键脚本已把引擎装到 `/Applications/Type4u.app` 并启动；切换到 Type4u 输入法时它也会**自动拉起**，一般无需手动管理。它的窗口是设置界面（记忆面板 / AI 配置 / 短语管理），可以随手关到后台。

手动启动（如果你没用一键脚本）：

```bash
open /Applications/Type4u.app   # 或 out/Type4u.app
```

想开机自启见下文「开机自动启动引擎（可选）」。

---

## 二、日常使用

用 **⌃Space**（或键盘上的 fn/🌐 键）切换到 Type4u，然后直接打字。

### 按键一览

| 按键 | 行为 |
|------|------|
| `a`–`z` | 进入拼音组合，候选窗自动弹出 |
| **空格** | 上屏当前高亮候选（拼音输入法的标准习惯） |
| **1–9** | 直接上屏对应序号的候选 |
| **回车** | 上屏当前高亮候选；无候选时原样上屏已输入的字母 |
| **↑ / ↓**、**Tab / ⇧Tab** | 在候选间移动高亮 |
| **退格** | 删除一个拼音字母，候选实时刷新 |
| **Esc** | 取消本次输入 |
| 标点 / 数字（无候选时） | 不参与组词，直接输入 |
| ⌘ / ⌃ / ⌥ 组合键 | 全部穿透给应用，快捷键不受影响 |

### 连续输入与「保留未消耗的拼音」

输入 `nihao` 后若选了单字「你」（只消耗 `ni`），剩下的 `hao` 会留在缓冲区继续出「好」的候选——多音节长句可以连着打，不用一个词一个词地清空。

### 候选从哪来

候选按分数混排，来源包括：你的**终身记忆库**（用得越多排越前）、拼音引擎（词组优先）、Trie 前缀补全（英文/代码）、拼写纠错，以及可选的 **LLM 重排**。每次选字都会写回记忆库，输入法会越用越懂你。

### 配置 LLM 增强（可选）

1. 打开 `Type4u.app` → 右侧 **AI 配置** 标签
2. 填 API 地址（OpenAI 兼容均可：OpenAI / Claude 网关 / Ollama / vLLM…）、API Key、模型名
3. 点 **测试连接** 确认连通，再点 **保存配置** —— 保存即生效，无需重启
4. 想关闭：清空 API Key 再保存

### 词库管理

设置界面右侧面板：

- **记忆**：词频统计、Top 10 高频词、输入历史；点词条旁 “×” 可**遗忘**（立即从候选中消失）
- **短语**：手动添加自定义短语（中文短语可直接用拼音打出）
- **导入/导出**：支持 `.txt`（空白分隔）、`.csv`、`.json`（字符串数组或本应用导出的格式）

---

## 三、故障排查

| 现象 | 原因与解决 |
|------|-----------|
| 切到 Type4u 后打字毫无反应（字母直接上屏） | 多半是旧版本的连接名 bug（`InputMethodConnectionName` 必须是 `com.type4u.inputmethod.IMK_Connection`，macOS 按 bundle ID 推导，旧版用了自定义名字导致系统永远连不上）。重新运行 `./install-mac.sh` 装新版，然后 `killall Type4uIM` 并重新切换输入法 |
| 只出拼音字母、没有候选窗 | 引擎没在运行且自动拉起失败（引擎不在 `/Applications`）。运行 `./install-mac.sh`，或手动 `open /Applications/Type4u.app`；用 `curl http://127.0.0.1:18765/health` 验证（应返回 `{"status":"ok",…}`） |
| 系统设置里找不到 Type4u | 新输入法要重新登录才注册。确认 `~/Library/Input Methods/Type4uIM.app` 存在后**注销重登** |
| 引擎启动报端口占用 | 18765 被占（多半是开了两个 Type4u.app）。引擎会照常启动但不服务输入法；关掉多余实例再启动 |
| 更新后行为没变 | 旧输入法进程还活着：`killall Type4uIM` 后重新切换到 Type4u，或注销重登 |
| 候选排序不理想 | 多用几次想要的词（记忆库会学习），或在「短语」里手动添加 |

高级排查：

```bash
# 系统是否能连上输入法（应输出 kr=0 Success 的端点）
launchctl print gui/$(id -u) | grep type4u

# 前台运行输入法看实时日志（每次按键都有 handle() 记录；Ctrl-C 退出后系统会自动重启它）
killall Type4uIM; ~/Library/Input\ Methods/Type4uIM.app/Contents/MacOS/Type4uIM
```

## 四、开机自动启动引擎（可选）

把 `Type4u.app` 拷到 `/Applications`，然后 **系统设置 → 通用 → 登录项与扩展 → 打开时启动**，点 “+” 添加 Type4u。此后每次登录引擎自动就绪。

## 五、卸载

```bash
# 移除输入法（先在系统设置的输入法列表里删掉 Type4u）
killall Type4uIM 2>/dev/null
rm -rf ~/Library/Input\ Methods/Type4uIM.app

# 移除引擎
killall type4u 2>/dev/null
rm -rf /Applications/Type4u.app ~/Applications/Type4u.app

# 删除本地词库与配置（可选，含终身记忆数据库）
rm -rf ~/Library/Application\ Support/com.type4u.inputmethod
```
