#!/bin/bash
# install-mac.sh — installs the single-process Type4u input method.
#
#   1. build if out/Type4uIM.app does not exist
#   2. stop any old Type4uIM / Tauri engine processes
#   3. copy Type4uIM.app to ~/Library/Input Methods/
#   4. refresh LaunchServices + input source list, then launch it
#
# Usage: ./install-mac.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUNDLE="$SCRIPT_DIR/out/Type4uIM.app"
DEST="$HOME/Library/Input Methods/Type4uIM.app"

if [ ! -d "$BUNDLE" ]; then
  echo "==> 未找到构建产物，先执行构建…"
  "$SCRIPT_DIR/build-mac.sh" release
fi

if [ ! -d "$BUNDLE" ]; then
  echo "ERROR: 构建后仍未找到 $BUNDLE" >&2
  exit 1
fi

echo "==> 停止旧进程（Type4uIM / 旧 Tauri 引擎）"
killall Type4uIM 2>/dev/null || true
killall type4u 2>/dev/null || true
killall Type4u 2>/dev/null || true

echo "==> 安装到 $DEST"
mkdir -p "$HOME/Library/Input Methods"
rm -rf "$DEST"
cp -a "$BUNDLE" "$DEST"

echo "==> 刷新输入法注册"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" 2>/dev/null || true
killall SystemUIServer 2>/dev/null || true

echo "==> 启动 Type4u（菜单栏 + 输入法服务）"
open "$DEST" || true

cat <<EOF

=== 安装完成 ===

Type4u.app 已安装到：
  $DEST

它是一个单进程应用：输入法、引擎、菜单栏和设置窗口都在同一个 App 里。
如果之前已经添加过 Type4u 输入法，无需重新添加；否则：

  系统设置 → 键盘 → 文字输入 → 输入法 → 编辑…
  点 “+”，在「简体中文」下选择 Type4u。

菜单栏的键盘图标可以打开记忆面板、试用编辑器、AI 配置与登录启动开关。
旧的 /Applications/Type4u.app（Tauri 版本）已不再使用，可手动删除。
EOF
