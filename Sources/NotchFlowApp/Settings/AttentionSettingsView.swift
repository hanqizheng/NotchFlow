import NotchFlowCore
import SwiftUI

struct AttentionSettingsView: View {
    @Bindable var settings: SettingsStore
    private var zh: Bool { settings.language == .zhHans }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSectionLabel(zh ? "刘海提示" : "Notch previews")
            SettingsCardGroup {
                option("bell.badge", zh ? "主动提醒" : "Show previews",
                       zh ? "关闭后仍保留待办和快捷键" : "Turning this off keeps the queue and shortcuts available",
                       $settings.attention.enabled)
                SettingsRowDivider()
                option("eye.slash", zh ? "跳过正在查看的会话" : "Skip the active session",
                       zh ? "只有确认当前标签正在前台时才静默" : "Only silence a verified foreground tab",
                       $settings.attention.suppressFrontmost)
                SettingsRowDivider()
                option("clock.arrow.circlepath", zh ? "一分钟后再提醒一次" : "Remind once after a minute",
                       zh ? "仅对未查看且仍在等待的请求生效" : "Only for unseen requests that still need you",
                       $settings.attention.remindOnce)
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
                option("exclamationmark.triangle", zh ? "任务失败" : "Failures",
                       zh ? "仅限 Agent 和多步骤任务" : "Agents and structured workflows only", $settings.attention.failures)
            }

            SettingsSectionLabel(zh ? "隐私与定位" : "Privacy and navigation")
            SettingsCardGroup {
                option("text.alignleft", zh ? "在自动提示中显示任务内容" : "Include task content in previews",
                       zh ? "可能包含任务标题、命令、提问或错误信息" : "May show titles, commands, questions or errors",
                       $settings.attention.showDetails)
                SettingsRowDivider()
                option("macwindow", zh ? "窗口自动化" : "Window Automation",
                       zh ? "支持 iTerm2 与系统终端的标签识别和跳转" : "Identify and navigate iTerm2 and Terminal tabs",
                       $settings.enableWindowAutomation)
            }

            Text(zh
                 ? "锁屏和屏幕休眠期间暂停显示。共享屏幕时建议关闭任务内容预览。按 \(settings.nextPendingShortcut.displayLabel) 依次查看待办，按 \(settings.jumpShortcut.displayLabel) 返回当前任务。"
                 : "Previews pause while locked or asleep. Keep content hidden when sharing your screen. Use \(settings.nextPendingShortcut.displayLabel) for the next request and \(settings.jumpShortcut.displayLabel) for the current task.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func option(_ icon: String, _ title: String, _ subtitle: String, _ binding: Binding<Bool>) -> some View {
        SettingsRow(icon: icon, title: title, subtitle: subtitle) {
            Toggle(title, isOn: binding).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
