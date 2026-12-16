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

    static func relativeTime(deltaSeconds: Int, lang: AppLanguage) -> String {
        if deltaSeconds < 2 { return lang == .zhHans ? "刚刚" : "now" }
        if deltaSeconds < 60 { return lang == .zhHans ? "\(deltaSeconds)s前" : "\(deltaSeconds)s ago" }
        return lang == .zhHans ? "\(deltaSeconds / 60)m前" : "\(deltaSeconds / 60)m ago"
    }

    // MARK: - Menu Bar (Simplified)
    static func menuToggleIsland(visible: Bool, lang: AppLanguage) -> String {
        switch (visible, lang) {
        case (true, .zhHans): return "隐藏灵动岛"
        case (true, .en): return "Hide Island"
        case (false, .zhHans): return "显示灵动岛"
        case (false, .en): return "Show Island"
        }
    }

    static func menuSettings(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "偏好设置..." : "Settings..."
    }

    static func menuClearActive(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "清空当前任务" : "Clear Active Tasks"
    }

    static func menuSyncTabs(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "同步 iTerm2 现有标签页" : "Sync Open iTerm2 Tabs"
    }

    static func syncTabsOnLaunchTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "实时同步 iTerm2 标签页生命周期" : "Live Sync iTerm2 Tab Lifecycle"
    }

    static func syncTabsOnLaunchDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "启动时联动现有标签页，并在新建/关闭 iTerm2 Tab 时自动增删同步" : "Sync open iTerm2 tabs on launch and automatically add or remove tabs as they open or close"
    }

    static func syncNow(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "立即同步" : "Sync Now"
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

    // MARK: - Settings Window Navigation
    static func settingsWindowTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "NotchFlow 设置" : "NotchFlow Settings"
    }

    static func searchPlaceholder(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "搜索设置..." : "Search settings..."
    }

    static func sectionGeneral(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "通用" : "General"
    }

    static func sectionWorkflow(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "Workflow 集成" : "Workflow"
    }

    static func sectionTerminal(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "Terminal 终端任务" : "Terminal Tasks"
    }

    static func navGroupCore(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "核心配置" : "Core"
    }

    static func navGroupIntegrations(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "任务接入" : "Integrations"
    }

    // MARK: - General Section
    static func launchAtLoginTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "开机自动启动" : "Launch at Login"
    }

    static func launchAtLoginDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "登录 macOS 时自动在后台启动 NotchFlow" : "Automatically start NotchFlow when you log in to macOS"
    }

    static func launchAtLoginApprovalDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "需要在「系统设置 → 登录项」中允许 NotchFlow 后台运行" : "Allow NotchFlow in System Settings → Login Items to take effect"
    }

    static func launchAtLoginUnavailableDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "请从 NotchFlow.app 应用包启动以管理开机自启" : "Run from NotchFlow.app bundle to manage Launch at Login"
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
        lang == .zhHans ? "灵动岛显示" : "Dynamic Island Display"
    }

    static func islandDisplayDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "开启或临时关闭顶部刘海屏展示，避免遮挡其他菜单栏应用" : "Show or temporarily hide the notch overlay to avoid covering menu bar items"
    }

    static func globalShortcutTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "全局显隐快捷键" : "Toggle Visibility Shortcut"
    }

    static func globalShortcutDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "任意应用下快速显示或隐藏 NotchFlow 灵动岛" : "Quickly show or hide the NotchFlow island from any app"
    }

    static func recordShortcut(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "录制快捷键" : "Record Shortcut"
    }

    static func recordingPrompt(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "请按下组合键..." : "Press keys..."
    }

    static func resetDefault(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "恢复默认" : "Reset"
    }

    static func languageTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "界面语言 / Language" : "Language / 界面语言"
    }

    static func languageDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "即时切换灵动岛与设置页面的中英双语显示" : "Switch UI language between Simplified Chinese and English immediately"
    }

    static func hoverExpandTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "鼠标悬停自动展开" : "Expand on Hover"
    }

    static func hoverExpandDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "关闭后仅在点击灵动岛时展开详情" : "When off, click the island to expand details"
    }

    static func hoverDelayTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "悬停展开延迟" : "Hover Expand Delay"
    }

    // MARK: - Workflow Section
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
        lang == .zhHans ? "命令行工具 (~/.local/bin/notchflow)" : "CLI Binary (~/.local/bin/notchflow)"
    }

    static func installCLILink(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "同步链接" : "Sync Link"
    }

    static func retainCompletedTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "任务结束后保留展示" : "Keep Completed Workflows"
    }

    static func retainCompletedDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "开启后完成/失败状态会留在灵动岛直到手动关闭；关闭后按倒计时自动收起" : "Retain terminal states until manually dismissed, or auto-dismiss after timeout"
    }

    static func autoDismissDelayTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "自动收起延迟" : "Auto-Dismiss Delay"
    }

    static func historyLimitTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "历史记录上限" : "Recent History Limit"
    }

    static func protocolHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "协议与接入示例" : "Protocol & Quick Usage"
    }

    static func behaviorHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "展示与留存策略" : "Retention & Behavior"
    }

    // MARK: - Terminal Section
    static func terminalTrackingTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "启用终端与 AI CLI 联动" : "Enable Terminal & AI CLI Tracking"
    }

    static func terminalTrackingDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "关闭后将暂停接收 iTerm2 与原生 Agent Hook 任务更新" : "Pause syncing live tasks from iTerm2 and native AI CLI hooks when off"
    }

    static func terminalBannerTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "iTerm2 实时终端与 AI CLI 联动" : "iTerm2 Live Terminal & AI CLI Sync"
    }

    static func terminalBannerDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "仅在 iTerm2 内生效，实时同步终端命令与原生 Agent Hook 的当前执行内容" : "Scoped to iTerm2 only. Syncs running commands and native agent hooks directly"
    }

    static func installAll(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "检测并接入" : "Scan & Connect"
    }

    static func rescanHosts(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "重新扫描" : "Rescan"
    }

    static func autoFocusTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "多任务自动切换到执行中" : "Auto-Switch to Running Task"
    }

    static func autoFocusDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "当前任务结束后或有新任务开始执行时，自动切换渲染执行中的任务" : "Automatically focus the running task when current finishes or another starts"
    }

    static func autoConnectHooksTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "自动检测并关联原生 Hook" : "Auto-Detect & Connect Native Hooks"
    }

    static func autoConnectHooksDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "启动或打开设置时自动扫描本机已安装的 Grok / Claude / Pi 并写入原生 Hook" : "Automatically detect installed Grok, Claude, and Pi CLIs and connect native hooks"
    }

    static func detectedBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "已检测" : "Detected"
    }

    static func notFoundBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "未安装" : "Not Found"
    }

    static func hooksHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "集成接入层" : "Integration Layers"
    }

    static func brandsHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "识别程序与品牌图标" : "Recognized Programs & Brand Icons"
    }

    static func thresholdsHeader(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "触发阈值与过滤" : "Thresholds & Filtering"
    }

    static func terminalThresholdTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "普通命令 / Node 最小耗时阈值" : "General / Node Min Duration"
    }

    static func terminalThresholdDesc(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "仅当进程运行超过设定秒数后才弹出灵动岛，过滤瞬时短命令" : "Only display commands running longer than this threshold"
    }

    static func agentThresholdTitle(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "AI CLI (Codex / Pi / Antigravity) 阈值" : "AI CLI (Codex / Pi / Antigravity) Threshold"
    }

    static func applyThreshold(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "同步到 ~/.zshrc" : "Sync to ~/.zshrc"
    }

    static func installedBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "已接入" : "Connected"
    }

    static func notInstalledBadge(_ lang: AppLanguage) -> String {
        lang == .zhHans ? "未接入" : "Off"
    }

    static func targetTitle(_ target: IntegrationTarget, lang: AppLanguage) -> String {
        switch (target, lang) {
        case (.iterm2Zsh, .zhHans): return "iTerm2 Zsh Shell Hook"
        case (.iterm2Zsh, .en): return "iTerm2 Zsh Shell Hook"
        case (.grok, .zhHans): return "Grok Build CLI 原生 Hook"
        case (.grok, .en): return "Grok Build CLI Native Hook"
        case (.claude, .zhHans): return "Claude Code 原生 Hook"
        case (.claude, .en): return "Claude Code Native Hook"
        case (.pi, .zhHans): return "Pi Agent 原生扩展"
        case (.pi, .en): return "Pi Agent Native Extension"
        }
    }

    static func targetDesc(_ target: IntegrationTarget, lang: AppLanguage) -> String {
        switch (target, lang) {
        case (.iterm2Zsh, .zhHans): return "~/.zshrc 仅 iTerm2 激活，覆盖 Node / Codex / Antigravity / Go / Rust"
        case (.iterm2Zsh, .en): return "Scoped to iTerm2 in ~/.zshrc for Node, Codex, Antigravity, Go, Rust"
        case (.grok, .zhHans): return "~/.grok/hooks/notchflow.json · 原生实时同步工具调用与多轮会话"
        case (.grok, .en): return "~/.grok/hooks/notchflow.json · Native live tool & session sync"
        case (.claude, .zhHans): return "~/.claude/settings.json · 原生实时同步 PreToolUse / PostToolUse / Stop"
        case (.claude, .en): return "~/.claude/settings.json · Native PreToolUse / PostToolUse / Stop sync"
        case (.pi, .zhHans): return "~/.pi/agent/extensions/notchflow.ts · 原生同步 input / tool_execution / settled"
        case (.pi, .en): return "~/.pi/agent/extensions/notchflow.ts · Native input / tool_execution / settled sync"
        }
    }

    static func brandDesc(_ brand: BrandKind, lang: AppLanguage) -> String {
        switch (brand, lang) {
        case (.claude, .zhHans): return "通过 Claude Code 原生 Hook 同步实时工具调用"
        case (.claude, .en): return "Synced via Claude Code native hooks"
        case (.grok, .zhHans): return "通过 Grok Build 原生 Hook 同步实时工具调用"
        case (.grok, .en): return "Synced via Grok Build native hooks"
        case (.codex, .zhHans): return "通过 iTerm2 Zsh 自动识别 codex 命令进程"
        case (.codex, .en): return "Auto-detected in iTerm2 Zsh for codex commands"
        case (.antigravity, .zhHans): return "通过 iTerm2 Zsh 自动识别 antigravity / agy 进程"
        case (.antigravity, .en): return "Auto-detected in iTerm2 Zsh for antigravity / agy"
        case (.pi, .zhHans): return "通过 Pi 原生扩展 (~/.pi/agent/extensions) 实时同步工具调用"
        case (.pi, .en): return "Synced via Pi native extension (~/.pi/agent/extensions)"
        case (.deepseek, .zhHans): return "通过 iTerm2 Zsh 自动识别 deepseek 命令进程"
        case (.deepseek, .en): return "Auto-detected in iTerm2 Zsh for deepseek commands"
        case (.node, .zhHans): return "识别 node / npm / pnpm / yarn / vite / next / bun 等进程"
        case (.node, .en): return "Detects node, npm, pnpm, yarn, vite, next, bun, etc."
        case (.go, .zhHans): return "识别 go / golangci-lint / dlv 等 Go 编译与测试进程"
        case (.go, .en): return "Detects go, golangci-lint, dlv processes"
        case (.rust, .zhHans): return "识别 cargo / rustc / rustup 等 Rust 构建进程"
        case (.rust, .en): return "Detects cargo, rustc, rustup processes"
        case (.terminal, .zhHans): return "纯终端通用 Shell（默认关闭，避免日常 ls/git 等干扰）"
        case (.terminal, .en): return "Generic bare shell tabs (off by default to avoid noise)"
        }
    }
}
