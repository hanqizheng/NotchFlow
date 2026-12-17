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
        case (.question, .zhHans): return "待选择"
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
        lang == .zhHans ? "隐藏灵动岛 (\(shortcut))" : "Hide Island (\(shortcut))"
    }

    static func jumpToTerminalHint(_ shortcut: String, _ lang: AppLanguage) -> String {
        lang == .zhHans ? "跳转终端 (\(shortcut))" : "Open Terminal (\(shortcut))"
    }

    static func relativeTime(deltaSeconds: Int, lang: AppLanguage) -> String {
        if deltaSeconds < 2 { return lang == .zhHans ? "刚刚" : "now" }
        if deltaSeconds < 60 { return lang == .zhHans ? "\(deltaSeconds)s前" : "\(deltaSeconds)s ago" }
        return lang == .zhHans ? "\(deltaSeconds / 60)m前" : "\(deltaSeconds / 60)m ago"
    }

    // MARK: - Menu Bar
    static func menuToggleIsland(visible: Bool, lang: AppLanguage) -> String {
        switch (visible, lang) {
        case (true, .zhHans): return "隐藏灵动岛"
        case (true, .en): return "Hide Island"
        case (false, .zhHans): return "显示灵动岛"
        case (false, .en): return "Show Island"
        }
    }

    static func menuToggleExpand(expanded: Bool, lang: AppLanguage) -> String {
        switch (expanded, lang) {
        case (true, .zhHans): return "收起灵动岛"
        case (true, .en): return "Collapse Island"
        case (false, .zhHans): return "展开灵动岛"
        case (false, .en): return "Expand Island"
        }
    }

    static func menuJumpToTerminal(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "跳转当前终端" : "Jump to Active Terminal"
    }

    static func menuSwitchWindow(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "切换终端窗口" : "Switch Terminal Window"
    }

    static func menuSwitchTab(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "切换任务标签" : "Switch Tab"
    }

    static func menuSettings(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "偏好设置..." : "Settings..."
    }

    static func menuClearActive(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "清空当前任务" : "Clear Active Tasks"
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
        lang == .zhHans ? "通用与岛外观" : "General"
    }

    static func sectionTerminalSync(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "终端同步" : "Terminal Sync"
    }

    static func sectionFilters(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "过滤与识别" : "Filters & Apps"
    }

    static func sectionIntegrations(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "接入与 CLI" : "Integrations"
    }

    // MARK: - General Section (Concise & Plain-Language)
    static func generalSystemHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "系统与外观" : "System & Display"
    }

    static func generalInteractionHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "展开与交互" : "Interaction"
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
        lang == .zhHans ? "显示灵动岛" : "Show Dynamic Island"
    }

    static func islandDisplayDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "在顶部刘海处展示实时任务状态" : "Show live task overlay at the notch"
    }

    static func globalShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "显隐快捷键" : "Toggle Shortcut"
    }

    static func globalShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "任意界面快速隐藏或呼出灵动岛" : "Show or hide the island from any app"
    }

    static func expandShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "展开快捷键" : "Expand Shortcut"
    }

    static func expandShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "任意界面快速展开或收起灵动岛详情" : "Expand or collapse the island from any app"
    }

    static func jumpShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "跳转终端快捷键" : "Jump to Terminal Shortcut"
    }

    static func jumpShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "任意界面一键切到当前任务的终端标签页" : "Focus the active task's terminal tab from any app"
    }

    static func switchWindowShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "切换窗口快捷键" : "Switch Window Shortcuts"
    }

    static func switchWindowShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "在多个终端窗口之间左右切换" : "Switch left or right across terminal windows"
    }

    static func switchTabShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "切换标签快捷键" : "Switch Tab Shortcuts"
    }

    static func switchTabShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "在当前窗口的任务标签之间左右切换" : "Switch left or right across tabs in the active window"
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
        lang == .zhHans ? "关闭后仅点击时展开详情" : "Click to expand when turned off"
    }

    static func hoverDelayTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "悬停延迟" : "Hover Delay"
    }

    static func retainCompletedTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "结束后保留卡片" : "Keep Finished Cards"
    }

    static func retainCompletedDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "保留直到手动关闭，关闭后将自动收起" : "Stay visible until dismissed, or auto-hide"
    }

    static func autoDismissDelayTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "自动收起延迟" : "Auto-Hide Delay"
    }

    static func historyLimitTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "历史记录上限" : "History Limit"
    }

    // MARK: - Terminal Sync Section
    static func terminalTrackingTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "开启终端同步" : "Enable Terminal Sync"
    }

    static func terminalTrackingDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "实时联动终端标签页与 AI CLI 状态" : "Sync terminal tabs and AI CLI live status"
    }

    static func syncTabsOnLaunchTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "自动跟随标签页开关" : "Follow Tab Open & Close"
    }

    static func syncTabsOnLaunchDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "终端打开或关闭标签页时，灵动岛即时同步" : "Add or remove cards immediately as tabs change"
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
        case (.activeTasksOnly, .zhHans): return "只显示 AI 会话与超过时长阈值的命令，空闲终端不打扰"
        case (.activeTasksOnly, .en): return "Show AI sessions and commands above threshold; hide idle shells"
        case (.mirrorAllTabs, .zhHans): return "1:1 同步所有终端标签页，一切以终端为准"
        case (.mirrorAllTabs, .en): return "1:1 mirror of every open terminal tab"
        case (.agentsOnly, .zhHans): return "只显示 Claude / Grok / Pi / Codex 等 AI 会话"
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
        case (.flattenAll, .zhHans): return "合并展示所有窗口的标签，当前窗口排在前面"
        case (.flattenAll, .en): return "Show tabs from all windows, frontmost window first"
        case (.focusedWindowOnly, .zhHans): return "只看当前聚焦窗口；后台待确认提示仍会弹出"
        case (.focusedWindowOnly, .en): return "Current window only; urgent prompts still surface"
        case (.groupByWindow, .zhHans): return "顶部按窗口切换，下方仅显示该窗口内的标签"
        case (.groupByWindow, .en): return "Switch windows at top, then browse tabs inside"
        }
    }

    static func terminalsHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "监听的终端应用" : "Terminal Apps"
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

    // MARK: - Filters & Apps Section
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
        lang == .zhHans ? "命令行 AI 延迟" : "Shell AI Delay"
    }

    static func agentThresholdDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "Codex / Antigravity 等经 Shell 识别的延迟秒数" : "Delay for shell-detected AI CLIs"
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

    static func brandsHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "识别程序与图标" : "Recognized Apps & Icons"
    }

    static func brandDesc(_ brand: BrandKind, lang: AppLanguage) -> String {
        switch (brand, lang) {
        case (.claude, .zhHans): return "Claude Code 原生实时事件"
        case (.claude, .en): return "Claude Code native hooks"
        case (.grok, .zhHans): return "Grok Build 原生实时事件"
        case (.grok, .en): return "Grok Build native hooks"
        case (.pi, .zhHans): return "Pi Agent 原生扩展事件"
        case (.pi, .en): return "Pi Agent native extension"
        case (.codex, .zhHans): return "识别 codex 命令进程"
        case (.codex, .en): return "Detects codex CLI"
        case (.antigravity, .zhHans): return "识别 antigravity / agy 进程"
        case (.antigravity, .en): return "Detects antigravity / agy"
        case (.deepseek, .zhHans): return "识别 deepseek 命令进程"
        case (.deepseek, .en): return "Detects deepseek CLI"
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

    // MARK: - Integrations & CLI Section
    static func integrationsBannerTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "一键接入本机环境" : "Connect Local Environment"
    }

    static func integrationsBannerDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "自动检测已安装的终端与 AI CLI，写入非破坏性 Hook" : "Detect installed terminals and AI CLIs and wire non-destructive hooks"
    }

    static func installAll(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "检测并接入" : "Scan & Connect"
    }

    static func rescanHosts(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "重新扫描" : "Rescan"
    }

    static func autoConnectHooksTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "自动接入原生 Hook" : "Auto-Connect Native Hooks"
    }

    static func autoConnectHooksDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "启动时自动关联已安装的 Grok / Claude / Pi" : "Automatically wire installed Grok, Claude & Pi"
    }

    static func hooksHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "Hook 与扩展状态" : "Hooks & Extensions"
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
        case (.grok, .zhHans): return "Grok Build 原生 Hook"
        case (.grok, .en): return "Grok Build Native Hook"
        case (.claude, .zhHans): return "Claude Code 原生 Hook"
        case (.claude, .en): return "Claude Code Native Hook"
        case (.pi, .zhHans): return "Pi Agent 原生扩展"
        case (.pi, .en): return "Pi Agent Native Extension"
        case (.antigravity, .zhHans): return "Antigravity 原生 Hook"
        case (.antigravity, .en): return "Antigravity Native Hook"
        case (.codex, .zhHans): return "Codex CLI 原生 Hook"
        case (.codex, .en): return "Codex CLI Native Hook"
        }
    }

    static func targetDesc(_ target: IntegrationTarget, lang: AppLanguage) -> String {
        switch (target, lang) {
        case (.iterm2Zsh, .zhHans): return "~/.zshrc · 捕获命令起止与退出码"
        case (.iterm2Zsh, .en): return "~/.zshrc · Captures command start, finish & exit code"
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
        lang == .zhHans ? "CLI 与本地协议" : "CLI & Local Protocol"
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
