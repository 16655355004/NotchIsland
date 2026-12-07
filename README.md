# NotchIsland

专为 MacBook 刘海屏打造的轻量级原生灵动岛应用（Swift + SwiftUI + AppKit，macOS 14+）。

<p align="center">
  <img src="Assets/AppIcon-1024.png" width="128" height="128" alt="NotchIsland Icon" />
</p>

## 核心功能

- **平时完全隐藏，悬停 / 快捷键即刻展开**
  - 空闲时 100% 隐藏在物理刘海内，零视觉打扰、不拦截菜单栏点击；支持单实例检测（重复打开自动唤起已有实例）。
  - 鼠标滑至顶部刘海弹性展开（`588 × 392` 宽屏双栏比例），内置 90ms 防误触延迟与全屏应用静默防误触，支持多屏跟随鼠标与图钉固定。
  - 内置零权限系统级全局快捷键：`⌃⌥Space`（展开/收起）、`⇧⌥V`（剪贴板）、`⇧⌥N`（快捷便签）、`⇧⌥A`（Antigravity）。
- **Antigravity 合规联动（`AGY`）**
  - **一键配置只读 Hook & 实时监控**：应用内支持一键安全注册只读观察脚本到 `~/.gemini/config/hooks.json`（带并发文件锁保护），实时同步多会话状态、步骤进度清单、思考过程与富文本 Markdown + 代码块一键复制。
  - **运行中刘海动效**：Antigravity 执行任务时，物理刘海两侧自动浮现四色星芒呼吸 Logo 与四色律动波浪条；任务完成（绿）、需要确认选择（琥珀）、执行失败（红）时自动弹出灵动岛提醒胶囊与提示音。
  - **快捷沙箱对话**：调用本机官方 `agy` CLI（`--output-format stream-json --sandbox`），支持多轮流式对话、最近工作目录快速切换、剪贴板内容一键发问、中文输入法与随时停止。
- **系统原生实时动效**
  - 基于 `IOKit.ps` 与 `CoreAudio`（零隐私权限弹窗）：插拔充电 / 适配器瓦数 / 低电量提醒、AirPods 与蓝牙音频连接及电量提示、键盘音量与静音丝滑 HUD。
- **系统监控 + 端口速查 + 番茄专注计时（`概览`）**
  - 按「活动监视器」口径统计已用内存（App / 联动 / 压缩 / 缓存）、内存趋势迷你折线图、Swap 占用、实时 CPU 占用与上下行网速。
  - 基于内核 `mmap / munmap` 安全回收闲置缓存；按应用聚合多进程内存排行与本机 TCP 监听端口速查，支持一键浏览器打开 `localhost:PORT`、复制地址与二次点击防误触安全关闭/清理。
  - 内置**番茄钟 / 专注倒计时**（5m / 15m / 25m / 45m 预设、暂停/继续/+5m），收起后自动在刘海两侧常驻实时倒计时，结束时弹出完成提醒胶囊与提示音。
- **持久化剪贴板管理（`剪贴板`）**
  - 最多记录 50 条文本、链接、文件与图片，图片独立 PNG 落盘缓存与内存缓存（重启不丢失且预览零卡顿）；支持关键词实时搜索、星标置顶、分类筛选、链接直达浏览器、文件/图片转存中转站及文本一键发送到 AGY 提问。
- **文件临时中转站（`中转`）**
  - 拖动文件至刘海自动弹开暂存，支持单个或一键「拖出全部」到任意应用，内置**抓取最新截图**、**多文件一键打包 ZIP** 与原生 **AirDrop 隔空投送**。
- **快捷便签 / 临时草稿框（`便签`）**
  - 支持最多 5 个本地自动保存草稿，原生支持中文输入法与 `⌘A / ⌘C / ⌘V / ⌘X / ⌘Z`。
- **开机自动启动**
  - 菜单栏一键开关（优先使用 macOS 14+ 原生 `SMAppService`，并兼容 `LaunchAgents` 回退）。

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
