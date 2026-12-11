<p align="center">
  <img src="assets/app-icon.png" width="128" height="128" alt="Kindle 漫画翻译 App Icon" />
</p>

<h1 align="center">Kindle 漫画翻译 (Kindle Comic Translator)</h1>

<p align="center">
  <strong>一款专为 macOS + Amazon Kindle 打造的原生实时英文漫画翻译伴侣工具</strong><br/>
  <em>A lightweight native macOS menu-bar companion that translates English comics in Amazon Kindle into Simplified Chinese in real time — right over the original speech bubbles.</em>
</p>

<p align="center">
  <a href="https://github.com/manuones/kindle-comic-translator/releases/latest">
    <img src="https://img.shields.io/badge/Download-v1.0.0%20DMG%20(Apple%20Silicon)-blue?style=for-the-badge" alt="Download DMG" />
  </a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B%20(Apple%20Silicon)-black?style=for-the-badge" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/License-MIT-green?style=for-the-badge" alt="MIT License" />
</p>

---

## 核心特性 / Highlights

- **原位气泡覆盖（In-place Bubble Overlay）**：使用原生透明点击穿透悬浮窗（`NSWindow`），自动跟随 Kindle 窗口与全屏空间，不抢焦点；自动吸取原气泡/旁白框底色并自适应字号居中排版简体中文，阅读体验媲美汉化版。
- **专为 Guided View 优化（Guided View Debounce）**：通过 `ScreenCaptureKit` 低开销监听画面变化——翻页/切换分格瞬间立刻清空上一格译文（零残影），缩放动画静止后自动触发识别与翻译。
- **纯原生极速架构（Native & Fast）**：零 Python / Electron 依赖，纯 Swift 调用 Apple Vision 本地 OCR（M4 约 100ms）+ OpenAI 兼容大模型翻译，端到端通常 **0.6–1.0 秒/格**，安装包仅 **1 MB**。
- **美漫针对性优化（Comic-Aware Pipeline）**：
  - Union-Find 空间聚类自动将同一气泡内的多行手写体英文合并为完整句子；
  - 自动过滤拟声词（SFX），保持画面干净；
  - 内置 8 句滚动上下文记忆（保持人名与称呼一致）+ 本地缓存（回翻 0ms 秒出）。
- **灵活的 OpenAI 兼容引擎**：内置 **DeepSeek / OpenAI / Gemini (OpenAI 兼容) / 本地 Ollama** 快捷预设，你的 API Key 仅保存在本机 `~/.config/kindle-comic-translator/config.json`。
- **完整桌面体验**：防双开单实例保护、一键显隐对照原图、录屏权限引导、原生开机自启动。

---

## 下载与安装 / Installation

> 适用环境：**Apple Silicon Mac (M1 / M2 / M3 / M4)**，**macOS 14.0+**，已安装官方 `Amazon Kindle.app`。

1. 前往 [**Releases 页面**](https://github.com/manuones/kindle-comic-translator/releases/latest) 下载 `KindleComicTranslator-v1.0.0-arm64.dmg`。
2. 双击打开 `.dmg`，将 `KindleComicTranslator.app` 拖入右侧的 **Applications（应用程序）** 文件夹。
3. **首次打开放行（Gatekeeper）**：由于本开源工具未使用付费 Apple Developer ID 公证，下载后首次打开可能提示“已损坏”或“无法验证开发者”。请在终端执行一行命令放行（仅首次需要）：
   ```bash
   xattr -cr /Applications/KindleComicTranslator.app
   ```
   （或在「系统设置 → 隐私与安全性」底部点击「仍要打开」。）
4. **授予录屏权限 & 填写 API Key**：
   - 首次启动会自动弹出设置窗口（或点击顶部菜单栏气泡图标 → **设置 API 与权限...**）。
   - 点击顶部提示条中的 **「打开系统设置」**，在 **录屏与系统录音** 中勾选 `KindleComicTranslator`（若未自动出现可点左下角 `+` 添加），然后点 **「授权后点此重启生效」**。
   - 选择一个大模型预设（推荐 DeepSeek 或 Gemini Flash），填入你自己的 API Key，点 **「测试连接与翻译」** 通过后保存。
5. 打开 `Amazon Kindle.app` 阅读英文漫画，翻页或切换 Guided View 分格即可自动原位显示简体中文！

---

## 全局快捷键 / Shortcuts

| 快捷键 | 功能 |
| :--- | :--- |
| `Option + H` (`⌥H`) | 一键隐藏 / 显示中文译文层（瞬间对照英文原图） |
| `Option + R` (`⌥R`) | 强制重新识别并翻译当前分格 |
| `Option + P` (`⌥P`) | 暂停 / 恢复自动监听 |

---

## 从源码编译 / Build from Source

只需安装 macOS Xcode Command Line Tools（`xcode-select --install`），无需 Xcode 工程或任何第三方包管理器：

```bash
git clone https://github.com/manuones/kindle-comic-translator.git
cd kindle-comic-translator

# 编译生成 build/KindleComicTranslator.app
./build.sh

# 一键打包可分发的 DMG 镜像（输出到 dist/）
./package_dmg.sh
```

---

## 技术原理 / How It Works

```text
Amazon Kindle Window (ScreenCaptureKit)
  ↓ 画面变动 → 立即清空上一格悬浮层（零残影）
  ↓ 连续 2 帧静止 (~360ms，避开 Guided View 缩放动效)
Apple Vision OCR (本地英文手写体识别)
  ↓ Union-Find 气泡聚类 + 背景底色采样
OpenAI-Compatible LLM API (DeepSeek / Gemini / OpenAI / Ollama)
  ↓ 滚动上下文记忆 + 跳过拟声词 + 本地缓存
AppKit 透明点击穿透悬浮窗 (自动跟随窗口 & 全屏空间)
```

> **隐私与合规说明 / Privacy & Compliance**：本工具仅通过 macOS 官方 `ScreenCaptureKit` 截取当前阅读画面进行本地 OCR 与翻译叠加，**不读取、不修改、不破解任何 Kindle 电子书文件或 DRM**；所有 API Key 仅存储于你的本机 `~/.config/kindle-comic-translator/config.json`。

---

## License

[MIT License](LICENSE) © 2026 [manuones](https://github.com/manuones)
