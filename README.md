<div align="center">

<img src="Assets/AppIcon-1024.png" width="120" height="120" alt="NotchIsland Icon" />

# NotchIsland

**专为 MacBook 刘海屏打造的原生极速灵动岛**

*零第三方依赖 · 纯原生 Swift 6 + SwiftUI + AppKit · 120Hz 丝滑交互*

<p>
  <a href="https://github.com/16655355004/NotchIsland/actions/workflows/ci.yml">
    <img src="https://github.com/16655355004/NotchIsland/actions/workflows/ci.yml/badge.svg" alt="Build & Safety Audit CI" />
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-yellow.svg" alt="License: MIT" />
  </a>
  <a href="https://www.apple.com/macos/">
    <img src="https://img.shields.io/badge/platform-macOS%2014.0%2B-007AFF.svg" alt="Platform: macOS 14.0+" />
  </a>
  <a href="https://swift.org">
    <img src="https://img.shields.io/badge/swift-6.0-F05138.svg" alt="Swift 6.0" />
  </a>
  <a href="https://github.com/16655355004/NotchIsland/releases/latest">
    <img src="https://img.shields.io/github/v/release/16655355004/NotchIsland?color=22c55e&label=release" alt="Latest Release" />
  </a>
</p>

<p>
  <strong>简体中文</strong> &nbsp;·&nbsp; <a href="README_EN.md">English</a>
</p>

</div>

---

## ✨ 为什么选择 NotchIsland？

NotchIsland 与 MacBook 物理刘海无缝融为一体：**平时 100% 隐藏零打扰**，鼠标移至顶部刘海即可按你的偏好**弹性展开完整灵动岛**或**直接浮出迷你任务窗口**。全栈使用 macOS 原生系统框架编写（无 Electron、无第三方库），内存轻盈、支持 120Hz 高刷丝滑滚动。

---

## 🚀 快速安装

### 方式一：一行命令自动安装（免 Gatekeeper 弹窗 · 推荐）

打开「终端」粘贴并回车，脚本将自动查询最新 Release、强制校验 **SHA-256 哈希**与 **`codesign` 代码签名**、安装至 `/Applications` 并直接启动：

```bash
curl -fsSL https://raw.githubusercontent.com/16655355004/NotchIsland/main/install.sh | bash
```

> 💡 安装完成后内置**后台自动下载更新 + 手动点击重启**功能，新版本将在后台完成下载与安全校验，点击「重启更新」即可零打断升级。

### 方式二：手动下载安装包（ZIP / DMG）

前往 [GitHub Releases](https://github.com/16655355004/NotchIsland/releases/latest) 下载 **`NotchIsland-x.x.x.zip`**（推荐）或 `NotchIsland-x.x.x.dmg`，将 `NotchIsland.app` 拖入 `Applications` 即可。

<details>
<summary>📖 首次打开如遇 macOS 安全提示，点此展开 30 秒纯鼠标解决指南</summary>

由于本项目为免费开源软件（未购买每年 $99 商业开发者公证证书），从浏览器手动下载后**首次打开**可能弹出“Apple 无法验证”提示，只需操作一次（之后永久秒开）：

1. 弹出提示框时，**✅ 点击左侧「完成 / 好」**（❌ 切勿点击「移到废纸篓」；安装包内同时附带《首次打不开请点我（图文指南）.pdf》）。
2. 打开 ** 系统设置 → 隐私与安全性**，滑至底部找到“已阻止使用 NotchIsland”，点击 **「仍要打开」** 并验证指纹/密码即可。
3. **或使用一行命令快速放行**：
   ```bash
   xattr -cr /Applications/NotchIsland.app && open /Applications/NotchIsland.app
   ```

</details>

---

## 🧩 核心功能一览

| 模块 | 核心能力 |
| :--- | :--- |
| **🪟 悬浮迷你任务坞** | 设为首选后，悬停刘海**不展开大岛**，直接在刘海下方弹性滑出 **5 × 2 应用图标网格**；兼容台前调度（Stage Manager）与程序坞兜底、严格 1 应用 1 卡片去重、错峰波浪弹出动画，点击即刻切换或重新拉起主窗口 |
| **⚡ 快捷启动（`⌘1`）** | 4 列常用 macOS 应用快捷启动器，支持右键移除与独立「管理」编辑模式，杜绝悬停误删 |
| **✨ Antigravity 联动（`⌘2`）** | 一键配置只读 Hook 实时监控多会话步骤与对话流、自动切换 **Gemini / Claude** 品牌标识；双样式刘海进度动效（环绕四色流光 / 刘海两侧进度环）；官方 `agy usage` 5h & 周额度监控与重置倒计时胶囊；内置沙箱快捷对话 |
| **📊 系统概览（`⌘3`）** | 活动监视器同口径内存统计（App / 联动 / 压缩 / 缓存）、实时 CPU & 网速折线图、安全 `mmap` 缓存整理、按应用聚合内存排行、本机 TCP 端口速查与**番茄专注计时器**（收起后常驻刘海倒计时） |
| **📋 剪贴板历史（`⌘4`）** | 持久化记录 50 条文本/链接/文件/图片（后台异步 PNG 落盘 + 有界内存缓存），支持实时搜索、星标置顶、**原生离线 Vision OCR 识字**、一键转存中转站或直接向 AGY 提问 |
| **📥 文件中转站（`⌘5`）** | 监听浏览器下载完成自动弹出**可拖出胶囊**；拖文件至刘海自动弹开暂存，支持最新下载/截图速取、离线 OCR、多文件一键打包 ZIP 与原生 **AirDrop 隔空投送** |
| **📝 快捷便签（`⌘6`）** | 最多 5 份本地自动保存草稿，完整支持中文输入法与 `⌘A / ⌘C / ⌘V / ⌘X / ⌘Z` |
| **🔤 全局划词助手** | 可选开启，任意应用划选文字即浮现暗黑玻璃胶囊：**复制 / 翻译**（有道智云 v3 或 `agy` CLI）/**问 AI**（支持 OpenAI 兼容自定义模型与 Gemini）/**存便签**；自动跳过密码框并支持按应用屏蔽 |
| **🖱️ 120Hz 丝滑滚轮** | 可选开启，全局普通鼠标滚轮模拟 Apple 触控板惯性丝滑滚动，支持细腻/标准/极速三档预设、方向反转、`Shift` 横向滚动与分应用排除 |
| **🔋 原生系统 HUD** | 基于 `IOKit.ps` 与 `CoreAudio` 零权限实现：插拔充电与适配器瓦数、低电量提醒、AirPods/蓝牙音频切换及电量、音量与静音灵动提示 |

---

## ⌨️ 快捷键速查

| 快捷键 | 作用范围 | 功能说明 |
| :--- | :--- | :--- |
| `⌃⌥Space` | 全局 | 展开 / 收起灵动岛 |
| `⇧⌥V` | 全局 | 直接打开「剪贴板」并固定 |
| `⇧⌥N` | 全局 | 直接打开「便签」并固定 |
| `⇧⌥A` | 全局 | 直接打开「Antigravity」并固定 |
| `⌘1` – `⌘6` | 展开态 | 在 6 个标签页之间瞬时切换 |
| `Esc` | 展开态 / 任务坞 | 快速收起灵动岛或迷你任务坞 |

---

## 🔐 安全与工程设计

- **钥匙串加密存储**：划词 AI 的 OpenAI API Key 与有道智云 `appSecret` 均存储于 macOS 系统 Keychain（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`），配置文件采用 `0o600` 原子替换写入消除 TOCTOU 窗口。
- **端到端更新校验**：更新源严格限定本仓库 GitHub Releases 与官方 CDN 域名，强制校验 **64 位 SHA-256 哈希**、**Bundle ID**、**`codesign --verify --deep --strict`** 与证书 **Team ID**，重启替换前再次复验签名。
- **HTTPS 强制保护**：划词 AI 自定义接口强制要求 `https://`（仅本机 `localhost` / `127.0.0.1` / `::1` 允许 HTTP）。
- **稳定签名保权**：本地构建脚本自动优先选用本机稳定代码签名证书，后续版本更新持久保留系统「辅助功能」等权限。
- **纯原生零卡顿渲染**：所有高频滚动列表与菜单弹窗均采用自研 AppKit 坐标指针追踪与滚动期状态抑制，消除无焦点面板下的重绘掉帧。

---

## 🛠️ 本地编译与打包

需要 **macOS 14.0+** 与 **Xcode / Swift 6.0** 工具链：

```bash
git clone https://github.com/16655355004/NotchIsland.git
cd NotchIsland

# 1. 编译 Release 并生成带稳定签名的 NotchIsland.app
./build_app.sh
open NotchIsland.app

# 2. 一键打包 ZIP、SHA-256 校验文件与 DMG 安装镜像
./package_dmg.sh
```

<details>
<summary>🔗 可选：手动配置 Antigravity 只读观察 Hook</summary>

应用内支持在状态栏菜单一键同步配置；如需手动注册，可将项目自带的只读观察脚本 `hooks/agy_status_hook.py` 挂接至 `~/.gemini/config/hooks.json` 的 `SessionStart`、`PreInvocation`、`PreToolUse`、`PostToolUse`、`PostInvocation`、`Stop` 事件。

</details>

---

## 📄 开源协议

本项目基于 [MIT License](LICENSE) 开源。
