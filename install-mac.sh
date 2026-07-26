#!/bin/bash
# install-mac.sh — 一键安装 Type4u 输入法到当前用户
#
#   1. 若还没有构建产物，先执行 ./build-mac.sh release
#   2. 把 Type4uIM.app 拷贝到 ~/Library/Input Methods/
#   3. 重启正在运行的旧输入法进程并刷新输入法列表
#
# 用法: ./install-mac.sh

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUNDLE="$SCRIPT_DIR/out/Type4u.app"
IMK_SRC="$BUNDLE/Contents/Resources/Type4uIM.app"
IMK_DEST="$HOME/Library/Input Methods/Type4uIM.app"

if [ ! -d "$IMK_SRC" ]; then
  echo "==> 未找到构建产物，先执行完整构建…"
  "$SCRIPT_DIR/build-mac.sh" release
fi

if [ ! -d "$IMK_SRC" ]; then
  echo "ERROR: 构建后仍未找到 $IMK_SRC" >&2
  exit 1
fi

echo "==> 停止旧的输入法/引擎进程（如有）"
killall Type4uIM 2>/dev/null || true
killall type4u 2>/dev/null || true

# 引擎装到 /Applications（不可写则退回 ~/Applications），
# 这样输入法激活时能通过 LaunchServices 找到并自动拉起它。
ENGINE_DEST="/Applications/Type4u.app"
if [ ! -w "/Applications" ]; then
  mkdir -p "$HOME/Applications"
  ENGINE_DEST="$HOME/Applications/Type4u.app"
fi
echo "==> 安装引擎 Type4u.app 到 $ENGINE_DEST"
rm -rf "$ENGINE_DEST"
cp -a "$BUNDLE" "$ENGINE_DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$ENGINE_DEST" 2>/dev/null || true

echo "==> 安装 Type4uIM.app 到 ~/Library/Input Methods/"
mkdir -p "$HOME/Library/Input Methods"
rm -rf "$IMK_DEST"
cp -a "$IMK_SRC" "$IMK_DEST"

echo "==> 后台启动补全引擎"
open -g "$ENGINE_DEST" || true

echo "==> 刷新输入法注册（会短暂重启菜单栏）"
killall SystemUIServer 2>/dev/null || true

cat <<EOF

=== 安装完成 ===

引擎已安装到 $ENGINE_DEST 并在后台启动
（切换到 Type4u 输入法时，引擎若未运行也会被自动拉起）。

接下来（只需做一次）：
  1. 打开 系统设置 → 键盘 → 文字输入 → 输入法 → 编辑…
  2. 点左下角 “+”，在「简体中文」分类下找到 “Type4u” 并添加
     （若列表里没有，请注销并重新登录后再试）

然后在任意应用里用 ⌃Space（或 fn/🌐）切换到 Type4u 开始输入。
详细用法与故障排查见 docs/macos-usage.md
EOF
