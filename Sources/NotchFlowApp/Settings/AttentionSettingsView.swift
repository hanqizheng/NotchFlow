import NotchFlowCore
import SwiftUI
import UserNotifications

struct AttentionSettingsView: View {
    @Bindable var settings: SettingsStore
    @State private var notificationDenied = false
    @State private var requestingAccess = false
    private var zh: Bool { settings.language == .zhHans }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSectionLabel(zh ? "显示与提醒" : "Display and alerts")
            SettingsCardGroup {
                option("bell.badge", zh ? "主动提醒" : "Show previews",
                       zh ? "关闭后仍保留待办和快捷键" : "Turning this off keeps the queue and shortcuts available",
                       $settings.attention.enabled)
                SettingsRowDivider()
                option("display.2", zh ? "跟随工作屏幕" : "Follow the working display",
                       zh ? "跟随前台窗口和鼠标跨屏移动，关闭后优先使用刘海屏" : "Follow the active window and pointer. Turn off to prefer the notch.",
                       $settings.attention.followDisplay)
                SettingsRowDivider()
                option("eye", zh ? "隐藏日常状态时仍提醒" : "Keep alerts when the island is hidden",
                       zh ? "隐藏运行状态，保留需要你关注的事件" : "Keep alerts even when routine progress is hidden",
                       $settings.attention.whileHidden)
                SettingsRowDivider()
                option("tray", zh ? "持续显示待办" : "Keep pending requests visible",
                       zh ? "提示收起后保留一行，直到 Agent 继续或结束" : "Keep a small row until the agent resumes or stops",
                       $settings.attention.persistent)
                SettingsRowDivider()
                option("bell.and.waves.left.and.right", zh ? "失焦强提醒" : "Prominent background alerts",
                       zh ? "在其他应用或屏幕工作时，待处理请求和失败会放大显示 12 秒，不抢焦点。" :
                       "Show requests and failures for 12 seconds in a larger island when working elsewhere. Keeps keyboard focus.",
                       $settings.attention.prominentWhenUnfocused)
                SettingsRowDivider()
                option("eye.slash", zh ? "跳过正在查看的会话" : "Skip the active session",
                       zh ? "只有确认当前标签正在前台时才静默" : "Only silence a verified foreground tab",
                       $settings.attention.suppressFrontmost)
                SettingsRowDivider()
                option("clock.arrow.circlepath", zh ? "一分钟后再提醒一次" : "Remind once after a minute",
                       zh ? "仅对未查看且仍在等待的请求生效" : "Only for unseen requests that still need you",
                       $settings.attention.remindOnce)
                SettingsRowDivider()
                option("speaker.wave.2", zh ? "提示音" : "Play a sound",
                       zh ? "新提示和再次提醒时播放，3 秒内只响一次" : "Sounds once per group, at most once every three seconds",
                       $settings.attention.sound)
                SettingsRowDivider()
                option("bell", zh ? "系统通知" : "System notifications",
                       zh ? "提醒进展异常、再次等待或任务结束。关闭再次提醒时立即通知，不显示任务内容。" :
                       "Notify on progress warnings, reminders and results, or immediately if reminders are off. No task text.",
                       notificationBinding)
                    .disabled(requestingAccess)
            }
            if notificationDenied {
                Text(zh ? "系统通知未获授权，请在系统设置的「通知」中允许 NotchFlow。其他提醒仍然有效。" :
                     "Allow NotchFlow in System Settings → Notifications. In-app alerts still work.")
                    .font(.caption).foregroundStyle(.orange)
            }

            SettingsSectionLabel(zh ? "哪些事件需要提醒" : "Notify me about")
            SettingsCardGroup {
                option("lock.open", zh ? "授权" : "Permissions",
                       zh ? "工具调用或命令审批" : "Tool and command approvals", $settings.attention.permissions)
                SettingsRowDivider()
                option("questionmark.bubble", zh ? "提问" : "Questions",
                       zh ? "需要回答或选择方案" : "Questions or choices", $settings.attention.questions)
                SettingsRowDivider()
                option("checkmark.circle", zh ? "确认与输入" : "Confirmations and input",
                       zh ? "模式切换和其他输入请求" : "Mode changes and other requests", $settings.attention.confirmations)
                SettingsRowDivider()
                option("waveform.path.ecg", zh ? "Agent 无进展与重复失败" : "Agent inactivity and repeated failures",
                       zh ? "5 分钟没有新活动时提示一次。编译、测试等延长至 15 分钟。不会停止任务。" :
                       "Warn once after 5 quiet minutes, or 15 for builds and tests. Never stop a task.",
                       $settings.attention.progressAlerts)
                SettingsRowDivider()
                option("exclamationmark.triangle", zh ? "任务失败" : "Failures",
                       zh ? "仅限 Agent 和多步骤任务" : "Agents and structured workflows only", $settings.attention.failures)
                SettingsRowDivider()
                option("checkmark.circle.fill", zh ? "任务完成" : "Completions",
                       zh ? "仅提醒新完成的 Agent 和多步骤任务" : "Only when an agent or structured workflow finishes",
                       $settings.attention.completions)
                SettingsRowDivider()
                option("clock.badge.checkmark", zh ? "离开期间汇总" : "While away",
                       zh ? "锁屏、休眠或闲置 2 分钟后，回来时汇总待办和结果" : "Catch up after lock, sleep or two minutes of inactivity",
                       $settings.attention.recap)
            }

            SettingsSectionLabel(zh ? "隐私与定位" : "Privacy and navigation")
            SettingsCardGroup {
                SettingsRow(icon: "eye", title: zh ? "灵动岛信息" : "Island content", subtitle: privacyDescription) {
                    Picker("", selection: $settings.attention.privacy) {
                        Text(zh ? "隐私" : "Private").tag(IslandPrivacy.minimal)
                        Text(zh ? "标准" : "Standard").tag(IslandPrivacy.standard)
                        Text(zh ? "详细" : "Detailed").tag(IslandPrivacy.detailed)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                SettingsRowDivider()
                option("macwindow", zh ? "窗口自动化" : "Window Automation",
                       zh ? "支持 iTerm2 与系统终端的标签识别和跳转" : "Identify and navigate iTerm2 and Terminal tabs",
                       $settings.enableWindowAutomation)
                SettingsRowDivider()
                option("arrow.uturn.backward", zh ? "处理后自动返回" : "Return automatically",
                       zh ? "仅当跳转的终端标签仍在前台、请求已恢复运行且没有其他待办时返回。" :
                       "Return only after the selected terminal request resumes, with its tab in front and no more requests.",
                       $settings.attention.autoReturn)
                    .disabled(!settings.enableWindowAutomation)
            }

            Text(zh
                 ? "锁屏和屏幕休眠期间暂停显示。共享屏幕时建议选择隐私模式。按 \(settings.nextPendingShortcut.displayLabel) 依次查看待办，按 \(settings.jumpShortcut.displayLabel) 返回当前任务。"
                 : "Previews pause while locked or asleep. Keep content hidden when sharing your screen. Use \(settings.nextPendingShortcut.displayLabel) for the next request and \(settings.jumpShortcut.displayLabel) for the current task.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var privacyDescription: String {
        switch settings.attention.privacy {
        case .minimal: return zh ? "仅显示来源、状态和时间，隐藏项目与正文" : "Source, status and time only"
        case .standard: return zh ? "显示项目名和动作类别，隐藏命令与正文" : "Include project and action category"
        case .detailed: return zh ? "可显示会话名、命令、提问和错误摘要" : "Include titles, commands, questions and errors"
        }
    }

    private var notificationBinding: Binding<Bool> {
        Binding(get: { settings.attention.notifications }, set: { enabled in
            notificationDenied = false
            guard enabled else {
                settings.attention.notifications = false
                return
            }
            guard Bundle.main.bundleIdentifier == "com.notchflow.app" else {
                notificationDenied = true
                return
            }
            requestingAccess = true
            Task { @MainActor in
                let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) == true
                settings.attention.notifications = granted
                notificationDenied = !granted
                requestingAccess = false
            }
        })
    }

    private func option(_ icon: String, _ title: String, _ subtitle: String, _ binding: Binding<Bool>) -> some View {
        SettingsRow(icon: icon, title: title, subtitle: subtitle) {
            Toggle(title, isOn: binding).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
