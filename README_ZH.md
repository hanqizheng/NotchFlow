<div align="center">

<img src="assets/AppIcon.png" width="88" height="88" alt="NotchFlow Icon" />

# NotchFlow

**贴合 MacBook 物理刘海的原生 macOS 灵动岛 —— 为 AI 编程 CLI 与多步骤工作流提供克制、即看即得的实时状态展示。**

[English](README.md) · [简体中文](README_ZH.md) · [AI 快速接入指南 (`llms.txt`)](llms.txt)

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?style=flat-square&logo=apple)](https://github.com/hanqizheng/NotchFlow/releases)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![License: CC BY-NC-SA 4.0](https://img.shields.io/badge/License-CC%20BY--NC--SA%204.0-lightgrey?style=flat-square)](LICENSE)

</div>

---

## 产品意图

同时跑多个 AI Coding Agent 或长耗时构建任务时，频繁切回终端确认*「还在跑吗？跑完了吗？是不是卡在等我确认权限？」*非常打断心流。

NotchFlow 将 MacBook Pro 物理刘海变成一条极简、近零开销（稳态 CPU `0.0% ~ 0.4%`）的环境状态栏：平时静默收起在刘海两侧，悬停、点击或按 **`⌥⇧E`** 即可展开查看实时步骤，自动把执行中/待操作标签置前，支持键盘左右切换标签与窗口（**`⌥⇧←/→`**、**`⇧⌘←/→`**）并一键跳转对应终端（**`⌥⇧J`**），按 **`⌥⇧N`** 随时隐藏。

---

## 两种核心模式

### 1. 实时 AI CLI、ADE 与终端模式（`activity`）
内置 **Grok Build CLI**、**Claude Code**、**Pi Agent**、**Antigravity**、**Codex CLI** 原生生命周期 Hook，支持 ADE 与编辑器宿主联动（**Orca**、**Cursor**、**VS Code**、**Windsurf**、**Zed**）及多终端标签页同步（**iTerm2**、**Terminal**、**Ghostty**、**WezTerm**、**Kitty**、**Warp**），提供三档同步模式（仅活跃任务 / 镜像全部标签 / 仅 AI Agent）、多窗口与宿主分组、收起态多 Agent 重叠状态角标、卡片内联 Subagent 进度追踪、自定义命令过滤，并自动识别 **DeepSeek**、**Node.js**、**Go**、**Rust**。自动同步真实会话标题、实时工具调用、单轮耗时及等待用户交互状态。

<div align="center">
  <img src="assets/mode-activity.gif" alt="NotchFlow 实时 AI CLI 与终端模式" width="680" />
</div>

### 2. 结构化工作流模式（`structured`）
通过本地 Unix Domain Socket（`notchflow` CLI），在任意脚本、构建发布流水线或 Agent 任务中推送多步骤进度、加权百分比与分段进度条。

<div align="center">
  <img src="assets/mode-structured.gif" alt="NotchFlow 结构化工作流模式" width="680" />
</div>

---

## 快速安装

### 一行命令安装并自动配置（macOS 14+，Apple Silicon）

自动下载最新校验版 DMG、安装至 `/Applications/NotchFlow.app`、解除首次隔离提示、软链 `~/.local/bin/notchflow`、自动检测并接入本机 AI CLI / iTerm2 Hook 后启动：

```bash
curl -fsSL https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/scripts/install.sh | bash
```

### 让你的 AI 助手直接帮你装好

把下面这句话直接发给 **Claude Code**、**Grok Build**、**Pi** 或 **Codex**：

```text
请按照 https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/llms.txt 为我安装并配置 NotchFlow，完成后运行 `notchflow doctor` 验证状态。
```

### 手动下载 DMG 安装

前往 [Releases](https://github.com/hanqizheng/NotchFlow/releases) 下载最新 `NotchFlow-x.y.z-arm64.dmg`，将 **NotchFlow** 拖入 **Applications**。因开源版未做付费证书公证，首次打开执行一次：

```bash
xattr -cr /Applications/NotchFlow.app && open /Applications/NotchFlow.app
```

---

## 常用 CLI 命令

```bash
notchflow setup                                        # 链接 CLI 并自动接入检测到的 Hook
notchflow doctor                                       # 检查 App 通信与各端 Hook 状态
notchflow run --title "发布流水线" \
  --step "编译:swift build -c release" \
  --step "测试:swift test"                              # 直接以结构化工作流模式运行任意命令
```

完整 CLI 与 IPC 协议说明见 [`llms.txt`](llms.txt)。

---

## 开源协议

采用 **知识共享 署名-非商业性使用-相同方式共享 4.0 国际许可协议（[CC BY-NC-SA 4.0](LICENSE)）** 发布：个人、学习及非商业场景可免费使用与分享，商业用途需另行获得授权。
