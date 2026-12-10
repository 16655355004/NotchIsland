<div align="center">

<img src="Assets/AppIcon-1024.png" width="120" height="120" alt="NotchIsland Icon" />

# NotchIsland

**A Native, Ultra-Fast Dynamic Island Crafted for MacBook Notch Displays**

*Zero Third-Party Dependencies · Pure Swift 6 + SwiftUI + AppKit · Silky 120Hz Interactions*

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
  <a href="README.md">简体中文</a> &nbsp;·&nbsp; <strong>English</strong>
</p>

</div>

---

## ✨ Why NotchIsland?

NotchIsland blends seamlessly into the physical MacBook notch: **100% invisible when idle with zero visual clutter**, and smoothly springs into either the **full Dynamic Island hub** or a **floating Mini Task Window Dock** the moment your cursor glides to the notch. Built exclusively with native Apple frameworks (`SwiftUI`, `AppKit`, `IOKit`, `CoreAudio`, `Carbon`, `Vision`, `Security`, `ServiceManagement`), it stays featherweight and butter-smooth at 120Hz.

---

## 🚀 Quick Install

### Option 1: One-Line Installer (Zero Gatekeeper Prompts · Recommended)

Paste into Terminal to automatically fetch the latest release, enforce **SHA-256 checksum** and **`codesign` verification**, install into `/Applications`, and launch immediately:

```bash
curl -fsSL https://raw.githubusercontent.com/16655355004/NotchIsland/main/install.sh | bash
```

> 💡 Built-in **silent background auto-download + manual one-click restart** keeps NotchIsland up to date without ever interrupting your active workflow.

### Option 2: Download ZIP / DMG Manually

Grab **`NotchIsland-x.x.x.zip`** (recommended) or `NotchIsland-x.x.x.dmg` from [GitHub Releases](https://github.com/16655355004/NotchIsland/releases/latest) and drag `NotchIsland.app` into `Applications`.

<details>
<summary>📖 First-Launch Gatekeeper Guide (If Downloaded via Browser)</summary>

Because NotchIsland is free open-source software without a paid Apple notarization certificate, macOS may show an "Apple could not verify" dialog on first launch:

1. Click **Done / OK** (do **not** click "Move to Trash").
2. Open **System Settings → Privacy & Security**, scroll to the bottom, and click **Open Anyway** next to NotchIsland.
3. **Or clear the browser quarantine attribute in Terminal**:
   ```bash
   xattr -cr /Applications/NotchIsland.app && open /Applications/NotchIsland.app
   ```

</details>

---

## 🧩 Feature Highlights

| Module | What It Does |
| :--- | :--- |
| **🪟 Floating Mini Task Dock** | Set as preferred hover mode to keep the notch unexpanded and glide out a **5 × 2 floating grid of running apps** beneath the notch; Stage Manager & Dock-reopen aware, strict 1-app-per-card deduplication, and staggered spring launch animation |
| **⚡ Quick Apps (`⌘1`)** | 4-column customizable app launcher with dedicated Manage mode and context menu removal to prevent accidental hover deletes |
| **✨ Antigravity Hub (`⌘2`)** | One-click read-only Hook setup for live multi-session monitoring, dynamic **Gemini / Claude** branding, dual notch animations (concentric 4-color halo or side ears), official `agy usage` 5h & weekly quota gauges with top-ear reset countdown pill, and sandboxed quick chat |
| **📊 System Overview (`⌘3`)** | Activity Monitor-aligned memory breakdown (App / Wired / Compressed / Cached), live CPU & network sparkline, safe `mmap` cache reclamation, per-app memory ranking, local TCP port inspector, and **Pomodoro Focus Timer** (persists in notch ears when collapsed) |
| **📋 Clipboard History (`⌘4`)** | Persistent 50-item history for text, links, files, and images (off-main PNG storage + bounded cache), instant search, pinning, **offline Vision OCR**, one-click send to File Shelf or Ask AGY |
| **📥 File Shelf (`⌘5`)** | Watches `~/Downloads` to pop out a **draggable download pill** from the notch; drag files to the notch to stage, grab recent downloads/screenshots, run offline OCR, batch-ZIP, or share via native **AirDrop** |
| **📝 Quick Notes (`⌘6`)** | Up to 5 auto-saved scratchpads with full IME and `⌘A / ⌘C / ⌘V / ⌘X / ⌘Z` support |
| **🔤 Global Selection Assistant** | Optional dark-glass floating pill on text selection anywhere: **Copy**, **Translate** (Youdao API v3 or `agy` CLI), **Ask AI** (OpenAI-compatible custom endpoints or Gemini), and **Save to Notes**; auto-skips password fields & supports per-app exclusions |
| **🖱️ 120Hz Smooth Scrolling** | Optional system-wide mouse wheel interpolator emulating Apple Trackpad inertia with Gentle / Standard / Fast presets, direction inversion, `Shift` horizontal scroll, and per-app exclusions |
| **🔋 Native System HUD** | Zero-permission `IOKit.ps` & `CoreAudio` live pills for power/adapter wattage, low battery alerts, AirPods/Bluetooth audio switching & battery, and volume/mute feedback |

---

## ⌨️ Keyboard Shortcuts

| Shortcut | Scope | Action |
| :--- | :--- | :--- |
| `⌃⌥Space` | Global | Toggle NotchIsland open / collapsed |
| `⇧⌥V` | Global | Open Clipboard History (pinned) |
| `⇧⌥N` | Global | Open Quick Notes (pinned) |
| `⇧⌥A` | Global | Open Antigravity Hub (pinned) |
| `⌘1` – `⌘6` | Expanded | Instantly switch across all 6 tabs |
| `Esc` | Expanded / Task Dock | Collapse immediately |

---

## 🔐 Security & Engineering

- **macOS Keychain Secret Storage**: OpenAI API keys and Youdao `appSecret` are stored in macOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`); sensitive local configs are written atomically with `0o600` POSIX permissions to eliminate TOCTOU windows.
- **Fail-Closed Self-Updater**: Restricted strictly to this repository's GitHub Releases and official GitHub asset CDNs; enforces **64-hex SHA-256 verification**, **Bundle ID**, **`codesign --verify --deep --strict`**, and **Team ID** consistency, with a second signature check immediately before atomic swap on restart.
- **HTTPS Enforcement**: Custom AI endpoints require `https://` (HTTP is allowed exclusively for loopback `localhost` / `127.0.0.1` / `::1`).
- **Stable Code Signing**: `build_app.sh` automatically prefers a local stable signing certificate so macOS Accessibility permissions persist across updates.
- **Zero-Lag Native Rendering**: All scrollable lists, grids, and the status menu popover use custom AppKit pointer tracking with scroll-burst suppression to deliver tear-free 120Hz scrolling inside non-activating panels.

---

## 🛠️ Build from Source

Requires **macOS 14.0+** and **Xcode / Swift 6.0**:

```bash
git clone https://github.com/16655355004/NotchIsland.git
cd NotchIsland

# 1. Build release bundle with stable code signing
./build_app.sh
open NotchIsland.app

# 2. Package ZIP, SHA-256 checksum, and DMG installer
./package_dmg.sh
```

<details>
<summary>🔗 Optional: Manual Antigravity Read-Only Hook Setup</summary>

You can sync hooks with one click from the menu bar popover. To configure manually, register `hooks/agy_status_hook.py` in `~/.gemini/config/hooks.json` for `SessionStart`, `PreInvocation`, `PreToolUse`, `PostToolUse`, `PostInvocation`, and `Stop`.

</details>

---

## 📄 License

Released under the [MIT License](LICENSE).
