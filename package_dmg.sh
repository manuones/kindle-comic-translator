#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="KindleComicTranslator"
VERSION="1.0.0"
APP_BUNDLE="$ROOT_DIR/build/$APP_NAME.app"
DIST_DIR="$ROOT_DIR/dist"
STAGE_DIR="$ROOT_DIR/build/dmg_stage"
DMG_PATH="$DIST_DIR/${APP_NAME}-v${VERSION}-arm64.dmg"

# 1. Build fresh app bundle
"$ROOT_DIR/build.sh"

# 2. Prepare clean DMG staging directory
rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR" "$DIST_DIR"

cp -R "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/安装与首次打开说明.txt" <<'EOF'
==================================================
  Kindle 漫画翻译 (KindleComicTranslator v1.0.0)
  适用机型：Apple Silicon Mac (M1 / M2 / M3 / M4)
  系统要求：macOS 14.0 及以上
==================================================

【第一步：安装】
直接将左侧的「KindleComicTranslator.app」拖入右侧的「Applications（应用程序）」文件夹即可。

【第二步：首次打开（解决 macOS“已损坏/无法验证开发者”提示）】
由于本工具未购买苹果付费开发者公证，通过微信、网盘或浏览器下载后，首次打开可能会被 macOS 安全机制拦截。任选以下一种方式放行（仅首次需要）：

  方式 A（推荐，打开「终端」执行一行命令即可）：
    xattr -cr /Applications/KindleComicTranslator.app

  方式 B（系统设置放行）：
    双击打开提示拦截后，点「完成」→ 打开「系统设置 → 隐私与安全性」→ 划到底部点击「仍要打开」。

【第三步：授予录屏权限 & 填写 API Key】
1. 打开应用后，首次会自动弹出设置窗口（也可点击顶部菜单栏气泡图标 →「设置 API 与权限...」）。
2. 点击顶部橙色条中的「打开系统设置」→ 在「录屏与系统录音」中开启 KindleComicTranslator（如列表未出现可点左下角 + 添加）→ 回到设置窗口点「授权后点此重启生效」。
3. 选择一个大模型预设（DeepSeek / OpenAI / Gemini / Ollama 本地），填入你自己的 API Key，点「测试连接与翻译」确认成功，保存即可！
   （注：API Key 仅保存在本机 ~/.config/kindle-comic-translator/config.json，绝不上传第三方。）

【阅读快捷键】
  Option + H ：一键隐藏/显示中文译文（随时对照英文原版）
  Option + R ：强制重新识别并翻译当前画面
  Option + P ：暂停/恢复自动翻译
EOF

echo "正在打包 DMG 镜像..."
hdiutil create \
  -volname "Kindle 漫画翻译 v${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

rm -rf "$STAGE_DIR"
echo "✅ 安装包已生成: $DMG_PATH"
ls -lh "$DMG_PATH"
