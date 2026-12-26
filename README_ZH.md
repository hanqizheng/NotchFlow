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

切换应用时，NotchFlow 跟随前台窗口。鼠标跨屏时，灵动岛也会移动。Agent 请求授权、提问或需要确认超过 1 秒时，提示会短暂展开，不抢输入焦点。3 秒内的同类提示会合并。鼠标移入可以停留阅读，普通提示 5 秒后收为一行待办，直到 Agent 继续工作、结束或取消。未查看的请求会在 1 分钟后再提醒一次。

Agent 或多步骤任务成功时提示 5 秒，失败时普通提示 3 秒。锁屏、休眠或闲置 2 分钟后，返回时会用 12 秒汇总期间收到的待办、失败和完成消息。点击仍然有效的任务可以返回处理，已归档的结果只计入汇总数字。

### v0.6.0 一眼看清谁在等你

收起时优先显示待授权、待回答或待确认，以及从本次请求开始的等待时间。多个请求同时出现时，只展示等待中的来源和待处理数量。普通运行显示用时、多任务数量或工作流进度。新结果最多占用收起态 15 秒。失焦强提醒可直接点击对应任务行，整个灵动岛没有二级弹窗。

**设置 → 提醒与隐私 → 灵动岛信息** 同时控制提示、汇总和展开列表。新安装默认「标准」，显示项目名与可识别的动作类别。「隐私」仅显示来源、状态、时间与进度。「详细」可以显示会话名、命令、提问和错误摘要。旧版未开启内容预览的用户会继续使用「隐私」。

### v0.5.0 桌面应用与 Agent 接入

在设置或 `notchflow doctor` 里，可以分别查看配置状态和上次收到事件的时间。宿主可能还需要你确认 Hook。接收记录保存在 `~/Library/Caches/NotchFlow/receipts`，仅包含接入来源、宿主和时间。桌面端按应用判断失焦，点击返回对应应用，审批仍在原应用完成。

| 来源 | 灵动岛可显示的状态 |
| --- | --- |
| ChatGPT Work 和 Codex | 本地 Codex 回合、提问、审批和中断。可在 `/hooks` 查看待确认项。普通聊天和未发出本地事件的云端任务不在覆盖范围内。 |
| Grok Build / Cursor 的 Agents Window | 通过 `~/.cursor/hooks.json` 接收提交、工具结果、失败、取消和完成。跳过工具授权 Hook，Grok CLI 继续使用独立配置。 |
| Antigravity App、IDE 和 CLI | 共用 `~/.gemini/config/hooks.json`。只用记录路径识别来源，不打开对话记录。桌面端的活跃回合有兼容的本地步骤数据库时，可识别等待审批。 |
| DeepSeek Harness | 在加载 dsh 插件的配置中跟踪回合、提问和审批。600 毫秒内自动处理的审批不会产生提示。 |

执行 `notchflow integrate install grok-desktop` 可接入 Agents Window。DeepSeek 先执行 `notchflow integrate install deepseek` 生成本地插件，再将 `<name>` 替换为实际配置名，执行 `dsh plugin --profile <name> add ~/.local/share/notchflow/dsh` 并重启该配置。断开时依次运行 `dsh plugin --profile <name> remove dsh-notchflow` 和 `notchflow integrate uninstall deepseek`。NotchFlow 不会自动修改 dsh 配置。

### v0.4.1 失焦强提醒

默认开启。切到其他应用，或开启「跟随工作屏幕」后将鼠标移至前台窗口所在屏幕之外时，授权、提问、确认、明确失败和连续失败会在工作屏幕顶部放大显示 12 秒，不抢键盘焦点。普通提示出现后才切走，仍未查看的等待请求也能升级一次。任务恢复或取消后立即撤回。正常完成和长时间无新活动仍使用普通提示。

Orca 等宿主按应用识别。开启「窗口自动化」并授权后，iTerm2 和系统终端还可以识别同一应用中未选中的标签。无法确认失焦时保留普通提醒。强提醒沿用任务内容、声音、静音和稍后提醒设置。可在 **设置 → 提醒与隐私 → 失焦强提醒** 中关闭，恢复原有提醒方式。

### 单层任务总览

展开灵动岛或选择菜单栏的「任务总览」。按待处理、失败、刚完成、进展异常、运行中的顺序查看任务，延后或静音的任务靠后。可用文件夹按钮按项目分组。每行只显示当前步骤进度或子任务汇总，不追加历史记录。点击带箭头的任务返回原应用，其他任务在当前列表中定位。打开总览不会把待办标记为已读。

- 在菜单栏的「会话提醒」中可组内置顶。待办行可直接延后 5 分钟或取消延时。菜单栏的「会话提醒」提供静音、仅提醒结果及 5、15、30 分钟延时。置顶和静音保留到任务移除或应用退出。新请求不会继承旧请求的延时。
- **进展提醒** 在 Agent 连续 5 分钟没有新活动时提示一次，编译和测试等长任务延长至 15 分钟。2 分钟内连续收到 3 次相同操作的失败记录也会提示。提示仅反映收到的事件，不会终止任务。可在「提醒与隐私」中关闭。
- **今日等待统计** 可从菜单栏查看。按本机当天观察到的等待区间计算次数、累计、平均和最长时间。并行请求分别计时，包含仍在等待的请求。恢复、取消、替换或移除时结束计时。只在本地保存已结束区间的当日汇总值。
- **⌥⇧B** 连续跳转后返回最初的应用。已有辅助功能权限时尝试恢复原窗口。同一终端内跳转且已允许窗口自动化时，也会尝试恢复原标签页。「处理后自动返回」默认关闭，开启后仅在已核实的目标终端标签仍在前台、该任务恢复运行且没有其他待办时触发。
- **⌥⇧K** 依次前往待办，置顶优先，其次按等待时间排序，跳过静音、仅结果和稍后提醒的请求。
- **⌥⇧J** 前往当前提示或选中的任务。**⌥⇧E** 展开或收起刘海。也可从菜单栏查看待办队列。
- **⌥⇧←/→** 和 **⇧⌘←/→** 切换任务与窗口。**⌥⇧N** 隐藏或显示日常状态，默认保留重要提醒。需要静默时可在菜单栏选择「暂停主动提醒」。

在 **设置 → 提醒与隐私** 中选择提醒类型。关闭「跟随工作屏幕」可优先使用刘海屏。声音和系统通知需单独开启。系统通知不含任务正文，在进展异常、再次提醒或任务结束时发送，关闭再次提醒时会在首次提示时发送。使用 iTerm2 或系统终端时，开启「窗口自动化」并允许 macOS 授权后，可精确跳转会话，并对确认正在前台查看的标签静默。无法确认时保留提醒，跳转会打开宿主应用或定位到对应任务行。

---

## 两种核心模式

### 1. 实时 AI CLI、ADE 与终端模式（`activity`）
内置 **Grok Build CLI**、**Claude Code**、**Pi Agent**、**Antigravity**、**Codex CLI** 原生生命周期 Hook，支持 ADE 与编辑器宿主联动（**Orca**、**Cursor**、**VS Code**、**Windsurf**、**Zed**）及多终端标签页同步（**iTerm2**、**Terminal**、**Ghostty**、**WezTerm**、**Kitty**、**Warp**），提供三档同步模式（仅活跃任务 / 镜像全部标签 / 仅 AI Agent）、多窗口与宿主快捷键切换、收起态多 Agent 重叠状态角标、卡片内联 Subagent 进度追踪、自定义命令过滤，并自动识别 **DeepSeek**、**Node.js**、**Go**、**Rust**。自动同步真实会话标题、实时工具调用、单轮耗时及等待用户交互状态。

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

运行以下命令即可下载最新正式版 ZIP 压缩包，将应用安装至 `/Applications/NotchFlow.app`，创建 `~/.local/bin/notchflow` 符号链接，接入检测到的 AI CLI 和 iTerm2 Hook，然后启动应用。

```bash
curl -fsSL https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/scripts/install.sh | bash
```

如需指定版本，仅支持 v0.6.0 及之后的签名版。将上方命令末尾的 `| bash` 改为 `| NOTCHFLOW_VERSION=0.6.0 bash`，并按需替换版本号。

安装脚本会用配套的 `.zip.sha256` 文件校验 ZIP 压缩包，验证应用和 CLI 的 Developer ID 签名，只有应用通过 macOS 门禁（Gatekeeper）检查后才会替换旧版。升级时若替换或配置失败，脚本会恢复旧版应用。请先解决配置冲突，再重新运行安装脚本。

手动断开的原生 Hook 在启动、重新扫描和 `notchflow setup` 时会保持断开。可在设置中重新接入，或运行 `notchflow integrate install <target>`。`notchflow doctor` 会逐项核对必需事件和对应命令。

升级 Zsh Hook 后请新开一次终端。之后修改时长阈值会从下一条被跟踪的命令开始生效。显式传入的 `--threshold` 和 `--agent-threshold` 优先于对应设置。

如果 `~/.local/bin/notchflow` 已被其他文件或链接占用，或 Hook 配置无法安全更新，`setup` 会停止并保留冲突项。若为首次安装，解决冲突后可重新运行 `/Applications/NotchFlow.app/Contents/MacOS/notchflow setup`。

### 让你的 AI 助手直接帮你装好

把下面这句话直接发给 **Claude Code**、**Grok Build**、**Pi** 或 **Codex**：

```text
请按照 https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/llms.txt 为我安装并配置 NotchFlow，完成后运行 `notchflow doctor` 验证状态。
```

### 手动下载 ZIP 安装

在 [GitHub Releases](https://github.com/hanqizheng/NotchFlow/releases) 的 **Assets** 下下载 `NotchFlow-0.6.0-arm64.zip` 或后续版本对应的 ZIP 压缩包。在「访达」中双击解压，将 **NotchFlow.app** 拖入「应用程序」文件夹，再从该文件夹打开应用。应用本身使用 Developer ID 签名，并附有 Apple 公证票据。

首次打开从互联网下载的应用时，macOS 可能会[询问是否确定打开](https://support.apple.com/zh-cn/102445)。如果系统提示无法验证开发者或无法检查恶意软件，请停止安装并核对版本。v0.2.0 及更早版本的 DMG 没有 Developer ID 签名，也未经过 Apple 公证。

如需本地开发，可在仓库根目录运行 `./scripts/bundle-app.sh`。默认生成的 `dist/NotchFlow.app` 使用临时签名，供本机使用。

---

## 常用 CLI 命令

```bash
notchflow setup                                        # 链接 CLI 并自动接入检测到的 Hook
notchflow doctor                                       # 检查 App 通信与各端 Hook 状态
notchflow run --title "发布流水线" \
  --step "编译:swift build -c release" \
  --step "测试:swift test"                              # 直接以结构化工作流模式运行任意命令
```

`notchflow run -- printf '%s\n' "A B"` 会原样传递每个参数。需要管道或变量展开时，请使用 `--step`、工作流文件或显式调用 Shell。

NotchFlow 会在启动时及之后每天清理非活跃 Hook 缓存，最多保留 500 个，保留期为 30 天。可用 `notchflow cache prune` 立即按此规则清理，或用 `notchflow cache clear` 清除全部非活跃缓存。运行中和等待输入的会话会保留。在 Agent 环境中设置 `NOTCHFLOW_PRIVATE=1` 后，新写入的 Hook 缓存会省略标题、工作目录、消息和活动文本，仍保留会话 ID 和状态。

完整 CLI 与 IPC 协议说明见 [`llms.txt`](llms.txt)。

---

## 开源协议

采用 **知识共享 署名-非商业性使用-相同方式共享 4.0 国际许可协议（[CC BY-NC-SA 4.0](LICENSE)）** 发布：个人、学习及非商业场景可免费使用与分享，商业用途需另行获得授权。
