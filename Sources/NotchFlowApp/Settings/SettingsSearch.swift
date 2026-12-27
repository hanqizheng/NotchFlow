import Foundation
import NotchFlowCore

/// Titles double as scroll IDs. Search both localizations so the keyboard
/// language need not match the current interface language.
struct SettingsSearchHit: Identifiable, Equatable {
    let section: SettingsSection
    let title: String
    var id: String { section.rawValue + "." + title }

    static func matches(_ query: String, language lang: AppLanguage) -> [Self] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return [] }
        var results: [Self] = []
        func add(_ section: SettingsSection, _ title: (AppLanguage) -> String, _ keywords: String = "") {
            let text = [title(.zhHans), title(.en), keywords].joined(separator: " ").lowercased()
            if terms.allSatisfy({ text.contains($0) }) {
                results.append(Self(section: section, title: title(lang)))
            }
        }
        for section in SettingsSection.allCases {
            add(section, { section.title(lang: $0) })
        }
        for option in AlertOption.allCases { add(.attention, option.title, option.keywords) }

        add(.sourcesSync, L10n.terminalTrackingTitle, "terminal 终端")
        add(.sourcesSync, L10n.syncTabsOnLaunchTitle, "立即同步 sync now")
        add(.sourcesSync, L10n.windowAutomationTitle, "applescript")
        for mode in TerminalSyncMode.allCases {
            add(.sourcesSync, { L10n.syncModeTitle(mode, lang: $0) }, "模式 sync mode")
        }
        for policy in MultiWindowPolicy.allCases {
            add(.sourcesSync, { L10n.multiWindowPolicyTitle(policy, lang: $0) }, "多窗口 window")
        }
        for host in HostAppKind.allCases { add(.sourcesSync, { _ in host.displayName }, host.rawValue + " 宿主 ade host") }
        for app in TerminalAppKind.allCases { add(.sourcesSync, { _ in app.displayName }, "terminal 终端") }

        add(.agentsHooks, L10n.autoConnectHooksTitle, "auto connect")
        for target in IntegrationTarget.allCases {
            add(.agentsHooks, { L10n.targetTitle(target, lang: $0) }, target.rawValue + " hook 接入")
        }
        add(.agentsHooks, L10n.socketStatusTitle, "ipc socket 协议 高级 advanced")
        add(.agentsHooks, L10n.cliBinaryTitle, "cli 高级 advanced")

        add(.filters, L10n.terminalThresholdTitle)
        add(.filters, L10n.agentThresholdTitle)
        add(.filters, L10n.ignoredCommandsTitle, "shell zsh")
        for brand in Self.runtimes { add(.filters, { _ in brand.displayName }, "运行时 runtime brand") }

        for action in GlobalHotKeyManager.Action.allCases {
            add(.shortcuts, action.title, "快捷键 hotkey shortcut")
        }
        add(.general, L10n.launchAtLoginTitle)
        add(.general, L10n.islandDisplayTitle)
        add(.general, L10n.autoFocusTitle)
        add(.general, L10n.hoverExpandTitle)
        add(.general, L10n.hoverDelayTitle)
        add(.general, L10n.retainCompletedTitle, "完成 历史 history")
        add(.general, L10n.autoDismissDelayTitle, "收起 dismiss")
        return results
    }

    static let runtimes: [BrandKind] = [.deepseek, .node, .go, .rust, .terminal]
}

enum AlertOption: CaseIterable {
    case enabled
    case followDisplay
    case whileHidden
    case persistent
    case prominentWhenUnfocused
    case suppressFrontmost
    case remindOnce
    case sound
    case notifications
    case permissions
    case questions
    case confirmations
    case progressAlerts
    case failures
    case completions
    case recap
    case privacy
    case windowAutomation
    case autoReturn

    func title(_ lang: AppLanguage) -> String {
        let zh = lang == .zhHans
        switch self {
        case .enabled: return zh ? "主动提醒" : "Show previews"
        case .followDisplay: return zh ? "跟随工作屏幕" : "Follow the working display"
        case .whileHidden: return zh ? "隐藏日常状态时仍提醒" : "Keep alerts when the island is hidden"
        case .persistent: return zh ? "持续显示待办" : "Keep pending requests visible"
        case .prominentWhenUnfocused: return zh ? "失焦强提醒" : "Prominent background alerts"
        case .suppressFrontmost: return zh ? "跳过正在查看的会话" : "Skip the active session"
        case .remindOnce: return zh ? "一分钟后再提醒一次" : "Remind once after a minute"
        case .sound: return zh ? "提示音" : "Play a sound"
        case .notifications: return zh ? "系统通知" : "System notifications"
        case .permissions: return zh ? "授权" : "Permissions"
        case .questions: return zh ? "提问" : "Questions"
        case .confirmations: return zh ? "确认与输入" : "Confirmations and input"
        case .progressAlerts: return zh ? "Agent 无进展与重复失败" : "Agent inactivity and repeated failures"
        case .failures: return zh ? "任务失败" : "Failures"
        case .completions: return zh ? "任务完成" : "Completions"
        case .recap: return zh ? "离开期间汇总" : "While away"
        case .privacy: return zh ? "灵动岛信息" : "Island content"
        case .windowAutomation: return zh ? "窗口自动化" : "Window Automation"
        case .autoReturn: return zh ? "处理后自动返回" : "Return automatically"
        }
    }

    var keywords: String {
        switch self {
        case .privacy: return "privacy private detailed 详细 隐私 标准"
        case .enabled: return "peek alert"
        case .permissions: return "审批 approval"
        case .progressAlerts: return "停滞 空闲 inactivity"
        default: return ""
        }
    }
}
