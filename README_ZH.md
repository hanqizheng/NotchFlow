<div align="center">

# NotchFlow

**专为 MacBook 刘海屏打造的原生 macOS 灵动岛 —— 实时联动 AI Coding CLI、iTerm2 会话与自定义 Workflow 进度。**

[English](README.md) · [简体中文](README_ZH.md)

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?style=flat-square&logo=apple)](https://github.com/hanqizheng/NotchFlow/releases)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![License: CC BY-NC-SA 4.0](https://img.shields.io/badge/License-CC%20BY--NC--SA%204.0-lightgrey?style=flat-square)](LICENSE)

</div>

---

## 项目简介

NotchFlow 使用 **Swift 6 + SwiftUI + AppKit (`NSPanel`)** 原生构建，贴合 MacBook Pro 物理刘海，在不打扰工作流的前提下实时呈现终端与流水线任务状态。

支持两种核心模式：

1. **实时终端与 AI CLI 模式（`activity`）**：面向 **iTerm2** 与主流 AI 编程工具，支持 **Grok Build CLI**、**Claude Code**、**Pi Agent** 的原生生命周期 Hook 实时工具流，同时自动识别 **Codex**、**Antigravity**、**DeepSeek**、**Node.js**、**Go**、**Rust** 进程。
2. **结构化 Workflow 模式（`structured`）**：通过高性能本地 Unix Domain Socket IPC（`notchflow` 命令行工具），在任意构建脚本、部署流水线或自动化任务中推送分步进度（`n/i` 计数、加权百分比、分段霓虹进度条与步骤时间线）。

---

## 核心特性

- **极致低性能开销**：基于 `CAShapeLayer` + `CABasicAnimation` 的 GPU 硬件合成加载动画，搭配 macOS 内核进程退出事件监听（`DispatchSource`），稳态 CPU 仅 **`0.0% ~ 0.4%`**，内存约 **`21 MB`**。
- **原生 Hook 自动检测与接入**：启动或打开设置页时自动扫描本机已安装的 **Grok Build**、**Claude Code**、**Pi Agent** 与 **iTerm2**，一键无损写入 Hook 配置。
- **iTerm2 标签页全生命周期实时同步**：重启 NotchFlow 时自动联动当前已打开的 iTerm2 AI CLI 会话，直接读取各工具的真实任务标题（与 iTerm2 Tab 保持一致）；打开或关闭终端 Tab 时灵动岛自动增删；多轮对话原地复用同一 Tab，按单轮任务耗时计时。
- **多任务智能切换焦点**：当前任务执行完成或后台任务开始执行时，自动切换渲染正在运行中的任务。
- **规范化品牌 Logo 与极简信息展示**：内置 Claude Code、Grok Build、Codex、Antigravity、Pi、DeepSeek、Node.js、Go、Rust 品牌矢量图标，状态指示器以右下角微缩徽章呈现，收起态仅显示品牌图标与紧凑耗时（如 `42s`、`1:52`、`1h34m`）。
- **全局快捷键显隐 & 中英双语设置页**：Raycast 风格深色设置界面，支持中英双语即时切换；任意应用下按 **`⌥⇧N`**（可自定义）秒级隐藏或显示灵动岛，永不遮挡其他菜单栏应用。

---

## 安装方式

### 方式一：下载预编译 DMG 安装包（推荐）

1. 前往 [Releases](https://github.com/hanqizheng/NotchFlow/releases) 页面下载最新版本的 `NotchFlow-x.y.z-arm64.dmg`。
2. 双击打开安装包，将 **NotchFlow** 拖入 **Applications（应用程序）** 文件夹。
3. 从「应用程序」中启动 **NotchFlow**。

> **首次打开 Gatekeeper 安全提示说明**  
> 由于当前开源版本未使用付费 Apple Developer ID 证书公证，首次运行可能会提示*“无法验证开发者”*或*“应用已损坏”*。  
> 在终端执行一次清除隔离属性命令即可正常打开：
> ```bash
> xattr -cr /Applications/NotchFlow.app
> open /Applications/NotchFlow.app
> ```
> 或前往 **系统设置 → 隐私与安全性** 点击 **仍要打开**。

### 方式二：从源码编译

环境要求：**macOS 14.0+**、**Xcode 16+ / Swift 6.0+**。

```bash
git clone https://github.com/hanqizheng/NotchFlow.git
cd NotchFlow
./scripts/bundle-app.sh
open dist/NotchFlow.app
```

本地构建定制样式的 DMG 安装包：

```bash
./scripts/create-dmg.sh
# 生成产物：dist/NotchFlow-0.1.0-arm64.dmg
```

---

## 快速上手

### 1. 接入终端与 AI CLI

点击顶部菜单栏 NotchFlow 图标 → **偏好设置（`⌘,`）→ Terminal 终端任务**：

- **自动检测并接入**：自动为检测到的 **Grok Build**（`~/.grok/hooks/notchflow.json`）、**Claude Code**（`~/.claude/settings.json`）与 **Pi Agent**（`~/.pi/agent/extensions/notchflow.ts`）安装原生 Hook，并可选接入 `~/.zshrc` 中的 iTerm2 Zsh Hook。
- **命令行工具链接**：NotchFlow 会自动将内置 CLI 软链至 `~/.local/bin/notchflow`，请确保 `~/.local/bin` 已加入 `$PATH`。

### 2. 推送结构化 Workflow

```bash
# 运行声明式 JSON 工作流
notchflow run --file examples/sample-workflow.json

# 或在任意脚本中通过 Unix Socket IPC 实时推送步骤进度
notchflow start --id deploy-1 --title "发布生产环境" \
  --step build:"编译 Release 产物" \
  --step test:"运行核心测试" \
  --step rollout:"灰度滚动上线"

notchflow step --id deploy-1 --step build --status running --progress 0.5 --detail "正在编译 arm64..."
notchflow step --id deploy-1 --step build --status succeeded --progress 1.0
notchflow finish --id deploy-1 --message "生产环境上线成功"
```

### 3. 全局快捷键

随时按下 **`⌥⇧N`**（可在 **设置 → 通用** 中自定义）快速隐藏或显示顶部灵动岛。

---

## 项目架构

- **`NotchFlowCore`**：核心状态模型、`WorkflowEngine`、Unix Domain Socket（`~/Library/Caches/NotchFlow/ipc.sock`）NDJSON IPC 服务端与客户端、`ITermSessionDiscovery`（基于 Darwin `sysctl` + `libproc`）、`IntegrationManager` 与本地配置持久化。
- **`NotchFlowApp`**：原生 macOS 菜单栏常驻应用（`LSUIElement`）、刘海屏几何适配 `NSPanel`、硬件加速 SwiftUI/AppKit 灵动岛视图、`ITermTabSyncMonitor` 实时同步器、Carbon 全局快捷键与 Raycast 风格设置窗口。
- **`NotchFlowCLI`（`notchflow`）**：高性能命令行客户端、工作流执行器、Zsh Hook 生成器以及 Grok Build / Claude Code / Pi Agent 原生 Hook 桥接器。

---

## 开源协议

本项目采用 **知识共享 署名-非商业性使用-相同方式共享 4.0 国际许可协议（[CC BY-NC-SA 4.0](LICENSE)）** 发布：

- **允许**：个人、学习及任何非商业场景下免费使用、修改与再分发（需保留署名并以相同协议共享修改后的衍生作品）。
- **禁止**：未经作者书面授权，不得将本项目或衍生作品用于商业用途。

`Sources/NotchFlowApp/Resources/Brands/` 目录中的第三方品牌图标版权与商标归其各自所有者所有，仅用于识别用户本机运行的开发者工具。
