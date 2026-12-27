<div align="center">

<img src="assets/readme/icon.png" width="88" height="88" alt="NotchFlow" />

# NotchFlow

**抬眼看向 MacBook 刘海，就知道哪个 AI 编程助手在等你。**<br>
跳到对应会话，在原应用里授权或回答，再一键回到手头的工作。

[快速安装](#快速安装) · [下载 Mac 版](https://github.com/hanqizheng/NotchFlow/releases/latest) · [支持的应用](#支持的应用) · [English](README.md)

<img src="assets/readme/requests-zh.gif" width="800" alt="Codex 请求执行命令，Claude Code 等待回答。收起预览后两条待办都保留，随着两个任务恢复运行，待办数量从两条减到零。" />

*在 macOS 上录制，使用示例任务和模拟菜单栏。*<br>
[v0.7.1](https://github.com/hanqizheng/NotchFlow/releases/tag/v0.7.1) 修复了设置中选中行的底色溢出卡片圆角的问题，并将选项标题与分隔线左对齐。<br>
[查看 v0.7.0 更新内容](https://github.com/hanqizheng/NotchFlow/releases/tag/v0.7.0)

</div>

## 快速安装

发布包适用于搭载 **Apple 芯片、运行 macOS 14 或更高版本**的 Mac。在终端中运行[安装脚本](scripts/install.sh)。

```bash
curl -fsSL https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/scripts/install.sh | bash
```

脚本将 `NotchFlow.app` 安装到 `/Applications`，创建 `~/.local/bin/notchflow` 链接，执行 `setup` 接入检测到的受支持工具，之后启动应用。接入过程中可能会修改助手的 Hook 配置和 `~/.zshrc`。

**验证接入**时，先运行 `~/.local/bin/notchflow doctor`。再到 Claude Code 或 Codex 开启一轮本地对话，看看刘海旁是否出现对应图标。有些工具需要你确认 Hook，Codex 用户可以用 `/hooks` 查看。安装或更新 Zsh Hook 后，请新开一个终端会话。

<details>
<summary>手动下载、仅安装不接入和常见问题</summary>

- **手动安装** — 下载 [NotchFlow-0.7.1-arm64.zip](https://github.com/hanqizheng/NotchFlow/releases/download/v0.7.1/NotchFlow-0.7.1-arm64.zip)，或在 [Releases](https://github.com/hanqizheng/NotchFlow/releases) 获取更新版本的 ZIP。解压后，把应用拖入「应用程序」再打开。应用已使用 Developer ID 签名并通过 Apple 公证。若 macOS 无法验证应用，请先停止安装并核对下载来源。
- **仅安装，暂不接入** — 把上面的 `| bash` 换成 `| NOTCHFLOW_NO_SETUP=1 NOTCHFLOW_NO_LAUNCH=1 bash`。启动前可以用 `/Applications/NotchFlow.app/Contents/MacOS/notchflow doctor` 查看配置。此时提示应用未运行或 CLI 链接尚未创建属于正常情况。全新安装后首次启动，默认会自动接入检测到的原生 Hook。
- **指定版本** — 用 `| NOTCHFLOW_VERSION=0.7.1 bash` 安装指定的签名版本。替换前，安装脚本会校验 ZIP 的 SHA-256、应用和 CLI 签名、版本及 Gatekeeper 检查结果。升级时若替换或接入失败，脚本会恢复原应用。
- **遇到配置冲突** — 保留 `~/.local/bin/notchflow` 原有的文件或链接，按提示检查冲突项。解决后重新运行安装脚本。首次安装也可以执行 `/Applications/NotchFlow.app/Contents/MacOS/notchflow setup` 继续接入。
- **让 AI 助手安装** — 请助手按 [llms.txt](llms.txt) 操作，并用 `notchflow doctor` 验证。

</details>

## 两个助手同时在等你，先处理哪个？

假设 Codex 想在 **Atlas** 里执行一条命令，Claude Code 同时在 **Orbit** 里问了你一个问题。刘海会先显示待处理数量。请求持续一秒后，预览自动展开，键盘焦点留在当前应用。三秒内到达的请求会合并显示。收起预览后，两条请求仍保留未读状态。

按 **⌥⇧E** 查看两条任务。点击带箭头的任务行，或按 **⌥⇧J** 跳到选中的任务。**授权和回答都在原应用里完成。** Atlas 恢复运行后，Orbit 仍排在最上方。处理完按 **⌥⇧B**，回到最初的应用。

<p align="center">
  <img src="assets/readme/overview-zh.png" width="600" alt="任务总览中，Atlas 待授权，Orbit 待回答，Aurora 执行失败，Harbor 已完成，Release 正在执行三步中的第二步。" />
</p>

点击「清除已结束」会移除已完成、失败和取消的任务。以上图为例，Atlas、Orbit 和正在构建的 Release 会留在列表中。Release 尚未上报进度百分比，因此显示 `2/3`，表示正在执行三步中的第二步。

| 快捷键 | 用途 |
| --- | --- |
| **⌥⇧E** | 展开或收起任务总览。点击文件夹图标可以按项目分组。 |
| **⌥⇧J** | 跳到正在预览或选中的任务。 |
| **⌥⇧K** | 跳到下一条待办。先处理置顶请求，再按等待时长从长到短处理。 |
| **⌥⇧B** | 连续跳转多次后，仍能回到最初的应用。 |
| **⌥⇧N** | 显示或隐藏日常状态。默认保留提醒，需要安静时可在菜单栏选择「暂停主动提醒」。 |

<details>
<summary>提醒、稍后处理和离开期间的摘要</summary>

- 普通预览显示五秒，鼠标悬停可延长。收起后会保留一行待办，直到助手恢复运行或结束。未查看的请求会在一分钟后再提醒一次。
- 在其他应用或屏幕工作时，待办和失败可以放大显示十二秒。在「设置 → 提醒与隐私」中调整「跟随工作屏幕」和「失焦强提醒」。提示音和系统通知默认关闭，系统通知不包含任务正文。
- 在任务行点击「稍后 5 分钟」。菜单栏的「会话提醒」还能置顶、静音、仅提醒结果，或延后 5、15、30 分钟。**⌥⇧K** 会跳过静音、仅提醒结果和已延后的会话。
- 五分钟没有新活动，或两分钟内连续出现三次相同失败时，应用会提醒你检查进展。构建和测试的无活动阈值为十五分钟。提醒不会停止任务。
- 锁屏、休眠或离开两分钟后，回来时会显示十二秒的摘要，列出待办、失败和完成情况。菜单栏的「今日等待统计」分别计算并行请求，只持久保存已结束等待的汇总数据。

</details>

<details>
<summary>自定义全局快捷键</summary>

在「设置 → 快捷键」中，可以逐个停用快捷键并保留组合键。**⌥⇧←/→** 切换任务，**⇧⌘←/→** 切换窗口或应用。全新安装时这四个快捷键默认关闭，升级时保留已有绑定。

</details>

## 支持的应用

| 来源 | 可以跟踪的内容 |
| --- | --- |
| Claude Code、Codex CLI、Grok Build CLI、Pi Agent | 通过本地 Hook 接收对话轮次、工具调用和输入请求。具体事件取决于工具。 |
| ChatGPT Work 和 Codex | 本地 Codex 任务、授权、提问和中断。普通聊天和未上报本地事件的云端任务不在覆盖范围内。 |
| Grok Build / Cursor Agents Window | 通过 Cursor Hook 接收提交、结果、失败和取消事件。该窗口没有工具授权事件。Grok CLI 单独接入。 |
| Antigravity App、IDE 和 CLI | 共用 Hook。桌面端识别授权请求还需要兼容的本地步骤数据库。 |
| DeepSeek Harness | 通过 dsh 插件接收已加载该插件的 profile 的对话、提问和授权事件。 |
| Orca、Cursor、VS Code、Windsurf、Zed | 按会话所在的应用归组。 |
| iTerm2、系统终端、Ghostty、WezTerm、Kitty、Warp | 可选「仅活跃任务」「镜像全部标签」「仅 AI Agent」，也可以在设置中过滤命令。 |

**精确跳转到标签页**适用于 iTerm2 和系统终端。请在「设置 → 提醒与隐私」打开「窗口自动化」，并按 macOS 提示授权。无法识别标签页时，会打开对应应用或定位到总览中的任务行。「处理后自动返回」默认关闭。

<details>
<summary>单独接入某个工具，或排查为什么收不到事件</summary>

打开「设置 → AI Agent 与接入」或点击「重新扫描」只检查状态。点击「检测并接入」可更新受支持的助手和终端配置。「启动时自动接入原生 Hook」在开启时和每次启动时生效。

如果本地连接建立失败，或设置无法读取、保存，应用会暂停修改接入配置。按设置中的提示选择「重试连接」「重新读取」或「重试保存」。设置文件损坏时，「备份并修复」会先保留原文件，再恢复能读取的内容。

```bash
notchflow doctor                       # 查看连接、Hook 配置和最近收到的事件
notchflow integrate status             # 列出接入状态
notchflow integrate install codex       # 接入或重新接入 Codex
notchflow integrate uninstall codex     # 断开 Codex
```

Agents Window 使用 `notchflow integrate install grok-desktop`。接入 DeepSeek 时，先执行 `notchflow integrate install deepseek`，再将 `<name>` 替换为你的 profile 名，执行 `dsh plugin --profile <name> add ~/.local/share/notchflow/dsh` 并重启该 profile。`BUNDLE READY` 仅表示插件文件已就绪，可以通过最近收到的事件确认插件是否加载。配置位置和移除步骤见[接入指南](llms.txt)。

</details>

## 隐私

共享屏幕前，可以在「设置 → 提醒与隐私 → 灵动岛信息」中切换显示范围。「隐私」隐藏项目名和任务正文。「标准」是新安装的默认选项，增加项目名和操作类别。「详细」还可能显示命令、问题和错误片段。

屏幕显示和本地 Hook 缓存分别控制。在助手的运行环境中设置 `NOTCHFLOW_PRIVATE=1`，后续写入的缓存会省略标题、目录、消息和活动正文，保留 ID、状态与时间戳。事件回执只记录接入来源、所在应用和时间。

应用启动时及每天都会清理缓存，最多保留 500 条非活跃记录，最长 30 天。`notchflow cache prune` 立即执行同样的清理，`notchflow cache clear` 清除非活跃记录。两者都保留正在运行和等待输入的会话。

## 跟踪一条命令

在 Swift 包目录里运行 `notchflow run -- swift test`，即可跟踪测试任务。`--` 之后的参数按原样传递，需要管道或变量展开时请显式调用 Shell。

<details>
<summary><strong>高级功能 · 用 Workflow 上报多步进度</strong></summary>

日常跟踪 AI 助手无需配置 Workflow。若想分别展示构建和测试两个阶段，可以按顺序运行以下命令。

```bash
notchflow run --title "Release" \
  --step "Build:swift build -c release" \
  --step "Test:swift test"
```

`run --step` 和 `run --file` 会执行 Shell 命令，只运行你信任的内容。[示例 JSON](examples/sample-workflow.json) 需要在仓库根目录中运行，并且已有 `dist/notchflow`。如果脚本自己执行命令，只需用 `start`、`step` 上报进度，最后用 `finish`、`fail` 或 `cancel` 结束。参见[本地 IPC v2 示例](llms.txt)。

</details>

## 本地开发与许可

使用 Swift 6 运行 `./scripts/bundle-app.sh`，默认生成供本机使用的临时签名应用 `dist/NotchFlow.app`。测试和打包步骤见[贡献指南](CONTRIBUTING.md)。

本项目采用 [CC BY-NC-SA 4.0](LICENSE) 协议。个人、教育及其他非商业用途需遵守协议条款，商业使用需事先获得许可。
