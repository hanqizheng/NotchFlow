import Foundation
import NotchFlowCore

enum L10n {
    // MARK: - Island Status & Controls
    static func status(_ status: WorkflowStatus, lang: AppLanguage) -> String {
        switch (status, lang) {
        case (.running, .zhHans): return "运行中"
        case (.running, .en): return "Running"
        case (.waitingForInput, .zhHans): return "待操作"
        case (.waitingForInput, .en): return "Action"
        case (.succeeded, .zhHans): return "已完成"
        case (.succeeded, .en): return "Done"
        case (.failed, .zhHans): return "失败"
        case (.failed, .en): return "Failed"
        case (.cancelled, .zhHans): return "已取消"
        case (.cancelled, .en): return "Cancelled"
        }
    }

    static func attentionCompactBadge(_ kind: AttentionKind?, lang: AppLanguage) -> String {
        switch (kind ?? .confirmation, lang) {
        case (.permission, .zhHans): return "待授权"
        case (.permission, .en): return "Allow?"
        case (.question, .zhHans): return "待回答"
        case (.question, .en): return "Reply?"
        case (.confirmation, .zhHans): return "待确认"
        case (.confirmation, .en): return "Input?"
        }
    }

    static func stepPending(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "等待" : "Pending"
    }

    static func stepSkipped(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "跳过" : "Skipped"
    }

    static func clearAll(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "清全部" : "Clear All"
    }

    static func clearCompleted(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "清已完成" : "Clear Done"
    }

    static func close(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "关闭" : "Close"
    }

    static func collapseTooltip(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "收起灵动岛" : "Collapse"
    }

    static func hideIslandTooltip(_ shortcut: String, _ lang: AppLanguage) -> String {
        lang == .zhHans ? "隐藏日常状态 (\(shortcut))" : "Hide routine status (\(shortcut))"
    }

    static func jumpToTerminalHint(_ shortcut: String, _ lang: AppLanguage) -> String {
        lang == .zhHans ? "跳转终端 (\(shortcut))" : "Open Terminal (\(shortcut))"
    }

    static func jumpToHostAppHint(_ appName: String, _ shortcut: String, _ lang: AppLanguage) -> String {
        lang == .zhHans ? "打开 \(appName) (\(shortcut))" : "Open \(appName) (\(shortcut))"
    }

    static func relativeTime(deltaSeconds: Int, lang: AppLanguage) -> String {
        if deltaSeconds < 2 { return lang == .zhHans ? "刚刚" : "now" }
        if deltaSeconds < 60 { return lang == .zhHans ? "\(deltaSeconds)s前" : "\(deltaSeconds)s ago" }
        return lang == .zhHans ? "\(deltaSeconds / 60)m前" : "\(deltaSeconds / 60)m ago"
    }

    // MARK: - Menu Bar
    static func menuToggleIsland(visible: Bool, lang: AppLanguage) -> String {
        switch (visible, lang) {
        case (true, .zhHans): return "隐藏日常状态"
        case (true, .en): return "Hide routine status"
        case (false, .zhHans): return "显示日常状态"
        case (false, .en): return "Show routine status"
        }
    }

    static func menuSettings(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "偏好设置..." : "Settings..."
    }

    static func menuSyncTabs(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "同步终端标签页" : "Sync Open Terminal Tabs"
    }

    static func menuQuit(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "退出 NotchFlow" : "Quit NotchFlow"
    }

    static func menuActiveSummary(active: Int, running: Int, lang: AppLanguage) -> String {
        if lang == .zhHans {
            return active == 0 ? "空闲 · 等待任务" : "活跃 \(active) · 运行中 \(running)"
        }
        return active == 0 ? "Idle · Listening" : "\(active) Active · \(running) Running"
    }

    // MARK: - Settings Navigation
    static func settingsWindowTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "NotchFlow 设置" : "NotchFlow Settings"
    }

    static func searchPlaceholder(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "搜索设置..." : "Search settings..."
    }

    static func sectionGeneral(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "通用与交互" : "General"
    }

    static func sectionSourcesSync(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "同步与宿主" : "Sources & Sync"
    }

    static func sectionAgentsHooks(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "AI Agent 与接入" : "Agents & Hooks"
    }

    static func sectionFilters(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "过滤规则" : "Filtering"
    }

    static func sectionShortcuts(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "快捷键" : "Shortcuts"
    }

    // MARK: - General Section (Concise & Plain-Language)
    static func generalSystemHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "系统与外观" : "System & Display"
    }

    static func generalInteractionHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "灵动岛交互" : "Island Interaction"
    }

    static func shortcutsHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "全局快捷键" : "Global Shortcuts"
    }

    static func resetAllShortcuts(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "全部恢复默认" : "Reset All"
    }

    static func resetAllShortcutsToast(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "已恢复全部默认快捷键" : "Reset all shortcuts"
    }

    static func launchAtLoginTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "开机自动启动" : "Launch at Login"
    }

    static func launchAtLoginDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "登录系统后自动在后台运行" : "Start automatically when you log in"
    }

    static func launchAtLoginApprovalDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "请在「系统设置 → 登录项」中允许运行" : "Approve in System Settings → Login Items"
    }

    static func launchAtLoginUnavailableDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "需从 NotchFlow.app 启动后配置" : "Requires running from NotchFlow.app"
    }

    static func launchAtLoginRequiresApprovalBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "需系统允许" : "Needs Approval"
    }

    static func launchAtLoginOpenSettings(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "打开登录项" : "Open Login Items"
    }

    static func launchAtLoginEnabledToast(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "已开启开机自启" : "Launch at Login enabled"
    }

    static func launchAtLoginDisabledToast(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "已关闭开机自启" : "Launch at Login disabled"
    }

    static func islandDisplayTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "显示日常状态" : "Show routine status"
    }

    static func islandDisplayDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "关闭后仍可在「提醒与隐私」中保留主动提醒" : "You can keep alerts enabled in Alerts & Privacy when this is off"
    }

    static func globalShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "显隐快捷键" : "Toggle Shortcut"
    }

    static func globalShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "显示或隐藏日常任务状态，不改变提醒设置" : "Toggle routine status without changing alert settings"
    }

    static func expandShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "展开快捷键" : "Expand Shortcut"
    }

    static func expandShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "任意界面快速展开或收起任务总览" : "Expand or collapse the island from any app"
    }

    static func jumpShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "跳转当前应用" : "Jump to Active App"
    }

    static func jumpShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "任意界面一键切到当前任务的终端或宿主应用" : "Focus the active task's terminal tab or host app"
    }

    static func switchWindowShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "切换窗口 / 宿主" : "Switch Window / Host"
    }

    static func switchWindowShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "在多个终端窗口或 ADE 宿主之间左右切换" : "Switch left or right across windows and ADE hosts"
    }

    static func switchTabShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "切换任务标签" : "Switch Task Tab"
    }

    static func switchTabShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "在当前窗口的任务标签之间左右切换" : "Switch left or right across tabs in the active group"
    }

    static func recordingPrompt(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "按下组合键..." : "Press keys..."
    }

    static func resetDefault(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "恢复默认" : "Reset"
    }

    static func languageTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "界面语言" : "Language"
    }

    static func languageDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "即时切换中英文界面" : "Switch between Chinese and English"
    }

    static func autoFocusTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "自动切到运行中任务" : "Auto-Switch to Running"
    }

    static func autoFocusDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "当前任务结束后自动切到下一个活跃任务" : "Focus the next active task when one finishes"
    }

    static func hoverExpandTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "悬停自动展开" : "Expand on Hover"
    }

    static func hoverExpandDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "关闭后仅点击时展开总览" : "Click to expand when turned off"
    }

    static func hoverDelayTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "悬停延迟" : "Hover Delay"
    }

    static func retainCompletedTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "结束后保留卡片" : "Keep Finished Cards"
    }

    static func retainCompletedDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "在总览中保留结果，直到手动清除。任务指定的自动清除时间优先。" : "Keep results in the overview until you clear them. Task-specific timeouts take priority."
    }

    static func autoDismissDelayTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "自动清除延迟" : "Auto-Clear Delay"
    }

    static func historyLimitTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "历史记录上限" : "History Limit"
    }

    // MARK: - Sources & Sync Section
    static func terminalTrackingTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "开启实时同步" : "Enable Live Sync"
    }

    static func terminalTrackingDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "实时联动终端标签页、ADE 宿主与 AI Agent 状态" : "Sync terminal tabs, ADE hosts & AI agent live status"
    }

    static func syncTabsOnLaunchTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "自动跟随标签页开关" : "Follow Tab Open & Close"
    }

    static func syncTabsOnLaunchDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "终端或 ADE 打开、关闭会话时，灵动岛即时同步" : "Add or remove cards immediately as sessions change"
    }

    static func syncNow(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "立即同步" : "Sync Now"
    }

    static func syncModeHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "同步模式" : "Sync Mode"
    }

    static func syncModeTitle(_ mode: TerminalSyncMode, lang: AppLanguage) -> String {
        switch (mode, lang) {
        case (.activeTasksOnly, .zhHans): return "仅活跃任务"
        case (.activeTasksOnly, .en): return "Active Tasks"
        case (.mirrorAllTabs, .zhHans): return "镜像全部标签"
        case (.mirrorAllTabs, .en): return "Mirror All Tabs"
        case (.agentsOnly, .zhHans): return "仅 AI Agent"
        case (.agentsOnly, .en): return "AI Agents Only"
        }
    }

    static func syncModeDesc(_ mode: TerminalSyncMode, lang: AppLanguage) -> String {
        switch (mode, lang) {
        case (.activeTasksOnly, .zhHans): return "显示 AI 会话与超过时长阈值的命令，隐藏空闲终端"
        case (.activeTasksOnly, .en): return "Show AI sessions and commands above threshold"
        case (.mirrorAllTabs, .zhHans): return "1:1 同步所有打开的终端标签与 ADE 会话"
        case (.mirrorAllTabs, .en): return "1:1 mirror of every open terminal tab & ADE session"
        case (.agentsOnly, .zhHans): return "只显示 AI Coding Agent 会话，忽略普通命令"
        case (.agentsOnly, .en): return "Show AI coding sessions only, ignore shell commands"
        }
    }

    static func multiWindowHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "多窗口策略" : "Multiple Windows"
    }

    static func windowAutomationTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "感知窗口与标签顺序" : "Window & Tab Order"
    }

    static func windowAutomationDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "支持多窗口区分、真实顺序与点击跳转（需授权终端控制）" : "Detect windows, exact tab order, and click-to-jump (Automation permission)"
    }

    static func multiWindowPolicyTitle(_ policy: MultiWindowPolicy, lang: AppLanguage) -> String {
        switch (policy, lang) {
        case (.flattenAll, .zhHans): return "全部平铺"
        case (.flattenAll, .en): return "Flatten All"
        case (.focusedWindowOnly, .zhHans): return "仅当前窗口"
        case (.focusedWindowOnly, .en): return "Focused Window"
        case (.groupByWindow, .zhHans): return "按窗口分组"
        case (.groupByWindow, .en): return "Group by Window"
        }
    }

    static func multiWindowPolicyDesc(_ policy: MultiWindowPolicy, lang: AppLanguage) -> String {
        switch (policy, lang) {
        case (.flattenAll, .zhHans): return "合并展示所有窗口与宿主的标签，当前窗口排在前面"
        case (.flattenAll, .en): return "Show tabs from all windows and hosts, frontmost first"
        case (.focusedWindowOnly, .zhHans): return "只看当前聚焦窗口；后台待确认提示仍会弹出"
        case (.focusedWindowOnly, .en): return "Current window only; urgent prompts still surface"
        case (.groupByWindow, .zhHans): return "使用快捷键切换窗口、宿主及组内任务"
        case (.groupByWindow, .en): return "Use shortcuts to move between hosts, windows and tasks"
        }
    }

    static func hostAppsHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "ADE 与编辑器宿主" : "ADE & Editor Hosts"
    }

    static func hostAppCapabilityDesc(_ app: HostAppKind, lang: AppLanguage) -> String {
        switch app {
        case .chatgpt:
            return lang == .zhHans ? "Work 本地任务 · 审批、提问与中断" : "Local Work tasks · approvals, questions & interrupts"
        case .grokBuild:
            return lang == .zhHans ? "Agents Window · 工具结果、结束与错误" : "Agents Window · tool results, completion & errors"
        case .antigravityApp, .antigravityIDE:
            return lang == .zhHans ? "原生回合与工具 · 本地状态可用时识别等待" : "Turns & tools · waiting when local state is available"
        case .deepseekHarness:
            return lang == .zhHans ? "需启用 dsh 插件 · 审批、提问与中断" : "Requires dsh plugin · approvals, questions & interrupts"
        default: break
        }
        if HostAppAdapterRegistry.adapter(for: app) != nil {
            return lang == .zhHans ? "原生会话发现 · 实时同步开关与点击激活" : "Native session discovery, live eviction & click-to-focus"
        }
        return lang == .zhHans ? "Hook 联动 · 接收内嵌终端与 Agent 实时事件" : "Hook sync for embedded terminals & agent sessions"
    }

    static func terminalsHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "终端应用" : "Terminal Apps"
    }

    static func terminalInstalledBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "已安装" : "Installed"
    }

    static func terminalNotInstalledBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "未安装" : "Not Found"
    }

    static func terminalCapabilityDesc(_ app: TerminalAppKind, lang: AppLanguage) -> String {
        if app.supportsWindowAutomation {
            return lang == .zhHans ? "支持标签同步、多窗口感知与点击跳转" : "Tab sync, window detection & click-to-focus"
        }
        return lang == .zhHans ? "支持标签同步（按进程树发现）" : "Tab sync via process tree discovery"
    }

    // MARK: - Filtering Section
    static func thresholdsHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "短命令过滤" : "Short Command Filter"
    }

    static func terminalThresholdTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "最短运行时间" : "Min Command Duration"
    }

    static func terminalThresholdDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "普通命令超过该秒数才显示，避免秒级命令闪烁" : "Ignore commands finishing faster than this"
    }

    static func agentThresholdTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "Shell 识别 AI 延迟" : "Shell AI Delay"
    }

    static func agentThresholdDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "未接入原生 Hook 时经 Shell 识别的 AI CLI 延迟秒数" : "Delay for shell-detected AI CLIs without native hooks"
    }

    static func ignoredCommandsTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "忽略命令列表" : "Ignored Commands"
    }

    static func ignoredCommandsDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "逗号分隔，匹配前缀的命令不触发渲染（如 ls, cd, git status）" : "Comma-separated prefixes to ignore (e.g. ls, cd, git status)"
    }

    static func saveAndSyncShell(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "保存并同步 Shell" : "Save & Sync Shell"
    }

    static func runtimesHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "开发运行时与通用命令" : "Runtimes & Shell Commands"
    }

    static func brandDesc(_ brand: BrandKind, lang: AppLanguage) -> String {
        switch (brand, lang) {
        case (.claude, .zhHans): return "Claude Code 原生实时事件"
        case (.claude, .en): return "Claude Code native hooks"
        case (.grok, .zhHans): return "Grok Build 原生实时事件"
        case (.grok, .en): return "Grok Build native hooks"
        case (.pi, .zhHans): return "Pi Agent 原生扩展事件"
        case (.pi, .en): return "Pi Agent native extension"
        case (.codex, .zhHans): return "Codex / ChatGPT Work 原生实时事件"
        case (.codex, .en): return "Codex / ChatGPT Work native hooks"
        case (.antigravity, .zhHans): return "Antigravity 原生实时事件"
        case (.antigravity, .en): return "Antigravity native hooks"
        case (.deepseek, .zhHans): return "DeepSeek Harness 插件与命令进程"
        case (.deepseek, .en): return "DeepSeek Harness plugin & CLI"
        case (.node, .zhHans): return "node / npm / pnpm / bun / vite 等"
        case (.node, .en): return "node, npm, pnpm, bun, vite, etc."
        case (.go, .zhHans): return "go / golangci-lint / dlv 等"
        case (.go, .en): return "go, golangci-lint, dlv"
        case (.rust, .zhHans): return "cargo / rustc / rustup 等"
        case (.rust, .en): return "cargo, rustc, rustup"
        case (.terminal, .zhHans): return "普通终端命令与 Shell 标签"
        case (.terminal, .en): return "Generic shell tabs & commands"
        }
    }

    // MARK: - Agents & Hooks Section
    static func integrationsBannerTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "一键接入本机环境" : "Connect Local Environment"
    }

    static func integrationsBannerDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "重新扫描仅检查状态。检测并接入会更新支持的 AI CLI 与终端配置。" : "Rescan checks status only. Scan & Connect updates supported agent and terminal configurations."
    }

    static func installAll(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "检测并接入" : "Scan & Connect"
    }

    static func rescanHosts(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "重新扫描" : "Rescan"
    }

    static func autoConnectHooksTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "启动时自动接入原生 Hook" : "Auto-Connect Native Hooks"
    }

    static func autoConnectHooksDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "自动关联本机检测到的所有支持原生 Hook 的 AI CLI" : "Automatically wire all detected native-hook AI CLIs on launch"
    }

    static func nativeAgentsHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "AI Coding Agents（原生接入与显示）" : "AI Coding Agents (Hooks & Visibility)"
    }

    static func shellHookHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "Shell 命令行接入" : "Shell Integration"
    }

    static func showInIslandLabel(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "显示" : "Show"
    }

    static func connectAction(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "接入" : "Connect"
    }

    static func disconnectAction(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "断开" : "Disconnect"
    }

    static func detectedBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "已检测" : "Detected"
    }

    static func notFoundBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "未安装" : "Not Found"
    }

    static func installedBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "已接入" : "Connected"
    }

    static func notInstalledBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "未接入" : "Off"
    }

    static func targetTitle(_ target: IntegrationTarget, lang: AppLanguage) -> String {
        switch (target, lang) {
        case (.iterm2Zsh, .zhHans): return "Zsh Shell Hook（多终端）"
        case (.iterm2Zsh, .en): return "Zsh Shell Hook (Multi-Terminal)"
        case (.grokDesktop, _): return "Grok Build / Cursor · Agents Window"
        case (.deepseek, _): return "DeepSeek Harness · dsh"
        case (.grok, .zhHans): return "Grok Build 原生 Hook"
        case (.grok, .en): return "Grok Build Native Hook"
        case (.claude, .zhHans): return "Claude Code 原生 Hook"
        case (.claude, .en): return "Claude Code Native Hook"
        case (.pi, .zhHans): return "Pi Agent 原生扩展"
        case (.pi, .en): return "Pi Agent Native Extension"
        case (.antigravity, .zhHans): return "Antigravity CLI / App / IDE"
        case (.antigravity, .en): return "Antigravity CLI / App / IDE"
        case (.codex, .zhHans): return "Codex / ChatGPT Work 原生 Hook"
        case (.codex, .en): return "Codex / ChatGPT Work Native Hook"
        }
    }

    static func targetDesc(_ target: IntegrationTarget, lang: AppLanguage) -> String {
        switch (target, lang) {
        case (.iterm2Zsh, .zhHans): return "~/.zshrc · 捕获命令起止与退出码"
        case (.iterm2Zsh, .en): return "~/.zshrc · Captures command start, finish & exit code"
        case (.grokDesktop, .zhHans): return "回合、工具结果与中断 · 不接管权限审批"
        case (.deepseek, .zhHans): return "回合、审批与提问 · 需在 dsh 配置中启用插件"
        case (.grokDesktop, .en), (.deepseek, .en): return target.capabilities
        case (.grok, .zhHans): return "~/.grok/hooks/notchflow.json · 实时工具与审批状态"
        case (.grok, .en): return "~/.grok/hooks/notchflow.json · Live tools & prompts"
        case (.claude, .zhHans): return "~/.claude/settings.json · 实时工具与审批状态"
        case (.claude, .en): return "~/.claude/settings.json · Live tools & prompts"
        case (.pi, .zhHans): return "~/.pi/agent/extensions/notchflow.ts · 实时对话与弹窗"
        case (.pi, .en): return "~/.pi/agent/extensions/notchflow.ts · Live turns & prompts"
        case (.antigravity, .zhHans): return "~/.gemini/config/hooks.json · 实时工具与对话状态"
        case (.antigravity, .en): return "~/.gemini/config/hooks.json · Live tools & turn status"
        case (.codex, .zhHans): return "~/.codex/hooks.json · 实时工具、审批与中断状态"
        case (.codex, .en): return "~/.codex/hooks.json · Live tools, approvals & interrupts"
        }
    }

    static func protocolHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "高级 · CLI 与本地协议" : "Advanced · CLI & Local Protocol"
    }

    static func socketStatusTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "Unix Socket IPC" : "Unix Socket IPC"
    }

    static func copyPath(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "复制路径" : "Copy Path"
    }

    static func copied(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "已复制" : "Copied"
    }

    static func cliBinaryTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "命令行工具" : "CLI Binary"
    }

    static func installCLILink(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "同步链接" : "Sync Link"
    }
}
