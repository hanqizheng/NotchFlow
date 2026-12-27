import AppKit
import NotchFlowCore
import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var settingsStore: SettingsStore
    private var lang: AppLanguage { settingsStore.language }
    let showToast: (String) -> Void
    @State private var launchAtLoginStatus = LaunchAtLoginStatus.unavailable
    @State private var draftDelay: Double?
    @State private var editingDelay = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSectionLabel(L10n.generalSystemHeader(lang))

            SettingsCardGroup {
                SettingsRow(
                    icon: "power.circle.fill",
                    title: L10n.launchAtLoginTitle(lang),
                    subtitle: launchAtLoginSubtitle
                ) {
                    HStack(spacing: 8) {
                        if launchAtLoginStatus == .requiresApproval {
                            StatusChip(
                                text: L10n.launchAtLoginRequiresApprovalBadge(lang),
                                color: Color(red: 0.96, green: 0.72, blue: 0.26)
                            )
                            Button(L10n.launchAtLoginOpenSettings(lang)) {
                                LaunchAtLoginManager.openSystemSettings()
                            }
                            .buttonStyle(RaycastPillButtonStyle())
                        }

                        Toggle(L10n.launchAtLoginTitle(lang), isOn: Binding(
                            get: { launchAtLoginStatus.isOn },
                            set: { shouldEnable in
                                do {
                                    launchAtLoginStatus = try LaunchAtLoginManager.setEnabled(shouldEnable)
                                    if launchAtLoginStatus == .requiresApproval {
                                        showToast(L10n.launchAtLoginRequiresApprovalBadge(lang))
                                    } else {
                                        showToast(
                                            launchAtLoginStatus == .enabled
                                                ? L10n.launchAtLoginEnabledToast(lang)
                                                : L10n.launchAtLoginDisabledToast(lang)
                                        )
                                    }
                                } catch {
                                    launchAtLoginStatus = LaunchAtLoginManager.currentStatus()
                                    showToast(error.localizedDescription)
                                }
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .disabled(launchAtLoginStatus == .unavailable)
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "macwindow.on.rectangle",
                    title: L10n.islandDisplayTitle(lang),
                    subtitle: L10n.islandDisplayDesc(lang)
                ) {
                    Toggle(L10n.islandDisplayTitle(lang), isOn: $settingsStore.islandEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
            }

            SettingsSectionLabel(L10n.generalInteractionHeader(lang))

            SettingsCardGroup {
                SettingsRow(
                    icon: "arrow.triangle.swap",
                    title: L10n.autoFocusTitle(lang),
                    subtitle: L10n.autoFocusDesc(lang)
                ) {
                    Toggle(L10n.autoFocusTitle(lang), isOn: $settingsStore.autoFocusRunningWorkflow)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "cursorarrow.motionlines",
                    title: L10n.hoverExpandTitle(lang),
                    subtitle: L10n.hoverExpandDesc(lang)
                ) {
                    Toggle(L10n.hoverExpandTitle(lang), isOn: $settingsStore.hoverToExpand)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "timer",
                    title: L10n.hoverDelayTitle(lang),
                    subtitle: lang == .zhHans ? "指针停留多久后展开总览" : "Wait before expanding the overview"
                ) {
                    HStack(spacing: 8) {
                        Slider(
                            value: Binding(
                                get: { draftDelay ?? Double(settingsStore.hoverExpandDelayMs) },
                                set: { value in
                                    if editingDelay { draftDelay = value }
                                    else { settingsStore.hoverExpandDelayMs = Int(value.rounded()) }
                                }
                            ),
                            in: 60...400,
                            step: 20,
                            onEditingChanged: { editing in
                                editingDelay = editing
                                if !editing, let value = draftDelay {
                                    settingsStore.hoverExpandDelayMs = Int(value.rounded())
                                    draftDelay = nil
                                }
                            }
                        )
                        .accessibilityLabel(L10n.hoverDelayTitle(lang))
                        .frame(width: 130)

                        Text("\(draftDelay.map { Int($0.rounded()) } ?? settingsStore.hoverExpandDelayMs)ms")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                .disabled(!settingsStore.hoverToExpand)

                SettingsRowDivider()

                SettingsRow(
                    icon: "pin.fill",
                    title: L10n.retainCompletedTitle(lang),
                    subtitle: L10n.retainCompletedDesc(lang)
                ) {
                    Toggle(L10n.retainCompletedTitle(lang), isOn: $settingsStore.retainCompletedWorkflows)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "hourglass",
                    title: L10n.autoDismissDelayTitle(lang),
                    subtitle: lang == .zhHans ? "关闭保留后，完成的任务将按此延迟清除" : "Used when keeping finished cards is off"
                ) {
                    Stepper(
                        "\(Int(settingsStore.defaultAutoDismissSeconds)) s",
                        value: $settingsStore.defaultAutoDismissSeconds,
                        in: 2...30,
                        step: 1
                    )
                    .accessibilityLabel(L10n.autoDismissDelayTitle(lang))
                    .font(.system(size: 12, design: .monospaced))
                }
                .disabled(settingsStore.retainCompletedWorkflows)
            }
        }
        .onAppear { launchAtLoginStatus = LaunchAtLoginManager.currentStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLoginStatus = LaunchAtLoginManager.currentStatus()
        }
    }

    private var launchAtLoginSubtitle: String {
        switch launchAtLoginStatus {
        case .requiresApproval:
            return L10n.launchAtLoginApprovalDesc(lang)
        case .unavailable:
            return L10n.launchAtLoginUnavailableDesc(lang)
        case .enabled, .disabled:
            return L10n.launchAtLoginDesc(lang)
        }
    }
}
