# NotchIsland

专为 MacBook 刘海屏打造的轻量级原生灵动岛应用（Swift + SwiftUI + AppKit，macOS 14+）。

<p align="center">
  <img src="Assets/AppIcon-1024.png" width="128" height="128" alt="NotchIsland Icon" />
</p>

## 核心功能

- **平时完全隐藏，悬停即刻展开**
  - 空闲时 100% 隐藏在物理刘海内，零视觉打扰、不拦截菜单栏点击。
  - 鼠标快速滑至顶部刘海即刻弹性展开（`588 × 392` 宽屏双栏比例），移开后整体平滑收缩回刘海；支持图钉固定展开。
- **Antigravity 合规联动（`AGY`）**
  - **实时会话只读监控**：通过 Antigravity 官方生命周期 Hooks（`~/.gemini/config/hooks.json`）只读同步多会话状态、当前焦点、完整步骤进度清单、最新思考过程（支持卡片内滚动）及最近对话与工具时间线，绝不干预任何权限审批。
  - **运行中刘海动效**：Antigravity 执行任务时，物理刘海两侧自动浮现四色星芒呼吸 Logo 与四色律动波浪条；任务完成（绿）、需要确认选择（琥珀）、执行失败（红）时自动弹出灵动岛提醒胶囊与提示音。
  - **快捷沙箱对话**：调用本机官方 `agy` CLI（`--output-format stream-json --sandbox`），支持多轮流式对话、中文输入法与随时停止。
- **系统原生实时动效**
  - 基于 `IOKit.ps` 与 `CoreAudio`（零隐私权限弹窗）：插拔充电 / 适配器瓦数 / 低电量提醒、AirPods 与蓝牙音频连接及电量提示、键盘音量与静音丝滑 HUD。
- **内存监控 + 一键清理 + 进程排行 & 端口速查（`概览`）**
  - 按「活动监视器」口径统计已用内存（App / 联动 / 压缩 / 缓存）、内存压力与 Swap 占用。
  - 基于内核 `mmap / munmap` 安全回收闲置缓存，无内存滞留；按应用聚合多进程内存排行，支持一键优雅退出高占用 App。
  - 内置本机 TCP 监听端口速查，支持一键复制 `http://localhost:PORT` 与安全清理端口进程。
- **持久化剪贴板管理（`剪贴板`）**
  - 最多记录 20 条文本、链接、文件与图片，自动持久化到本地，重启不丢失；支持星标置顶、分类筛选、右侧全文/图片滚动预览，点击复制不抢占焦点。
- **文件临时中转站（`中转`）**
  - 拖动文件至刘海自动弹开暂存，支持单个或一键「拖出全部」到任意应用（Finder / 微信 / 浏览器等）。
- **快捷便签 / 临时草稿框（`便签`）**
  - 支持最多 5 个本地自动保存草稿，原生支持中文输入法与 `⌘A / ⌘C / ⌘V / ⌘X / ⌘Z`。
- **开机自动启动**
  - 菜单栏一键开关（标准 `~/Library/LaunchAgents` 管理）。

## 编译与打包

需要 macOS 14+ 及 Xcode / Swift 6 工具链：

```bash
git clone https://github.com/16655355004/NotchIsland.git
cd NotchIsland

# 编译并生成 NotchIsland.app
./build_app.sh
open NotchIsland.app

# 打包为 DMG 安装镜像（含 App 图标与 Applications 快捷方式）
./package_dmg.sh
```

## 可选：启用 Antigravity 实时进度与提醒

在 `~/.gemini/config/hooks.json` 中注册本项目自带的只读观察脚本 `hooks/agy_status_hook.py`（分别挂接 `SessionStart`、`PreInvocation`、`PreToolUse`、`PostToolUse`、`PostInvocation`、`Stop` 事件）即可开启刘海动效与任务进度同步。
