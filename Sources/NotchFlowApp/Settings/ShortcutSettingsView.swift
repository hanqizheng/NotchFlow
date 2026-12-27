import NotchFlowCore
import SwiftUI

extension GlobalHotKeyManager.Action {
    func title(_ lang: AppLanguage) -> String {
        let zh = lang == .zhHans
        switch self {
        case .toggleIsland: return L10n.globalShortcutTitle(lang)
        case .toggleExpand: return L10n.expandShortcutTitle(lang)
        case .nextPending: return zh ? "前往下一个待办" : "Next pending request"
        case .returnToWork: return zh ? "返回工作窗口" : "Return to work"
        case .jumpToTerminal: return L10n.jumpShortcutTitle(lang)
        case .switchTabPrev: return zh ? "上一个任务标签" : "Previous task tab"
        case .switchTabNext: return zh ? "下一个任务标签" : "Next task tab"
        case .switchWindowPrev: return zh ? "上一个窗口或宿主" : "Previous window or host"
        case .switchWindowNext: return zh ? "下一个窗口或宿主" : "Next window or host"
        }
    }
}

struct ShortcutSettingsView: View {
    @Bindable var settingsStore: SettingsStore
    let showToast: (String) -> Void
    @State private var recording: GlobalHotKeyManager.Action?
    private var lang: AppLanguage { settingsStore.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                SettingsSectionLabel(L10n.shortcutsHeader(lang))
                Spacer()
                Button(L10n.resetAllShortcuts(lang)) {
                    recording = nil
                    settingsStore.resetAllShortcuts()
                    showToast(L10n.resetAllShortcutsToast(lang))
                }
                .buttonStyle(RaycastPillButtonStyle())
            }

            Text(lang == .zhHans ? "打开开关后，组合键会在所有应用中生效。关闭开关可释放组合键并保留你的设置。"
                 : "Enabled shortcuts work in every app. Switch a shortcut off to release its keys and keep the binding.")
                .font(.callout).foregroundStyle(.secondary)

            SettingsCardGroup {
                row(.toggleIsland, "command", L10n.globalShortcutDesc(lang),
                    $settingsStore.toggleShortcut, .defaultToggleIsland)
                SettingsRowDivider()
                row(.toggleExpand, "arrow.up.left.and.arrow.down.right", L10n.expandShortcutDesc(lang),
                    $settingsStore.expandShortcut, .defaultToggleExpand)
                SettingsRowDivider()
                row(.nextPending, "tray.full",
                    lang == .zhHans ? "置顶优先，跳过稍后提醒和静音的请求" : "Pinned first, skipping snoozed and muted requests",
                    $settingsStore.nextPendingShortcut, .defaultNextPending)
                SettingsRowDivider()
                row(.returnToWork, "arrow.uturn.backward",
                    lang == .zhHans ? "返回最初的应用。已有辅助功能权限时尝试定位原窗口。" : "Return to the original app or its window if Accessibility is enabled.",
                    $settingsStore.returnShortcut, .defaultReturnToWork)
                SettingsRowDivider()
                row(.jumpToTerminal, "arrow.up.forward.app.fill", L10n.jumpShortcutDesc(lang),
                    $settingsStore.jumpShortcut, .defaultJumpToTerminal)
            }

            SettingsCardGroup {
                row(.switchTabPrev, "arrow.left", L10n.switchTabShortcutDesc(lang),
                    $settingsStore.switchTabPrevShortcut, .defaultSwitchTabPrev)
                SettingsRowDivider()
                row(.switchTabNext, "arrow.right", L10n.switchTabShortcutDesc(lang),
                    $settingsStore.switchTabNextShortcut, .defaultSwitchTabNext)
                SettingsRowDivider()
                row(.switchWindowPrev, "rectangle.stack", L10n.switchWindowShortcutDesc(lang),
                    $settingsStore.switchWindowPrevShortcut, .defaultSwitchWindowPrev)
                SettingsRowDivider()
                row(.switchWindowNext, "rectangle.stack", L10n.switchWindowShortcutDesc(lang),
                    $settingsStore.switchWindowNextShortcut, .defaultSwitchWindowNext)
            }
        }
    }

    private func row(_ action: GlobalHotKeyManager.Action, _ icon: String, _ subtitle: String,
                     _ binding: Binding<ShortcutBinding>, _ standard: ShortcutBinding) -> some View {
        let title = action.title(lang)
        let failure = settingsStore.shortcutFailures[action]
        return VStack(alignment: .leading, spacing: 0) {
            SettingsRow(icon: icon, title: title, subtitle: subtitle) {
                HStack(spacing: 8) {
                    ShortcutRecorderButton(binding: binding, language: lang, action: action, recording: $recording)
                        .disabled(!binding.wrappedValue.isEnabled)
                        .accessibilityLabel(title)
                        .accessibilityValue(binding.wrappedValue.displayLabel)
                    Button(L10n.resetDefault(lang)) {
                        recording = nil
                        binding.wrappedValue = standard
                    }
                        .buttonStyle(RaycastPillButtonStyle())
                        .accessibilityLabel(L10n.resetDefault(lang) + " " + title)
                    Toggle(title, isOn: binding.isEnabled)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
            if let failure {
                Text(lang == .zhHans ? "无法注册 \(failure)，请检查冲突或改用其他组合键。"
                     : "Could not register \(failure). Choose another shortcut or check for conflicts.")
                    .font(.callout).foregroundStyle(.orange)
                    .padding(.horizontal, 14).padding(.bottom, 10)
            }
        }
    }
}
