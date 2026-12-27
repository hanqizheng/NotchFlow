import AppKit
import NotchFlowCore
import SwiftUI

struct SourceSettingsView: View {
    @Bindable var settingsStore: SettingsStore
    private var lang: AppLanguage { settingsStore.language }
    let store: WorkflowStore
    @State private var installedHosts: Set<HostAppKind>?
    @State private var installedTerminals: Set<TerminalAppKind>?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCardGroup {
                SettingsRow(
                    icon: "macwindow.on.rectangle",
                    title: L10n.terminalTrackingTitle(lang),
                    subtitle: L10n.terminalTrackingDesc(lang)
                ) {
                    Toggle(L10n.terminalTrackingTitle(lang), isOn: $settingsStore.terminalTrackingEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "arrow.triangle.2.circlepath",
                    title: L10n.syncTabsOnLaunchTitle(lang),
                    subtitle: L10n.syncTabsOnLaunchDesc(lang)
                ) {
                    HStack(spacing: 8) {
                        Button(store.syncInProgress ? (lang == .zhHans ? "同步中…" : "Syncing…") : L10n.syncNow(lang)) {
                            Task { await store.syncNow() }
                        }
                        .buttonStyle(RaycastPillButtonStyle())
                        .disabled(store.syncInProgress || store.lastError != nil)

                        Toggle(L10n.syncTabsOnLaunchTitle(lang), isOn: $settingsStore.syncExistingTerminalTabsOnLaunch)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                    }
                }
            }

            if let status = store.syncFeedback, !store.syncInProgress {
                Text(status).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            SettingsSectionLabel(L10n.syncModeHeader(lang))

            SettingsCardGroup {
                let modes: [TerminalSyncMode] = [.activeTasksOnly, .mirrorAllTabs, .agentsOnly]
                ForEach(Array(modes.enumerated()), id: \.element.rawValue) { idx, mode in
                    if idx > 0 { SettingsRowDivider() }
                    SelectableOptionRow(
                        title: L10n.syncModeTitle(mode, lang: lang),
                        subtitle: L10n.syncModeDesc(mode, lang: lang),
                        selected: settingsStore.terminalSyncMode == mode,
                        accent: Color(red: 0.24, green: 0.66, blue: 0.98)
                    ) {
                        settingsStore.terminalSyncMode = mode
                    }
                }
            }

            SettingsSectionLabel(L10n.multiWindowHeader(lang))

            SettingsCardGroup {
                SettingsRow(
                    icon: "macwindow.on.rectangle",
                    title: L10n.windowAutomationTitle(lang),
                    subtitle: L10n.windowAutomationDesc(lang)
                ) {
                    Toggle(L10n.windowAutomationTitle(lang), isOn: $settingsStore.enableWindowAutomation)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                let policies: [MultiWindowPolicy] = [.flattenAll, .focusedWindowOnly, .groupByWindow]
                ForEach(policies, id: \.rawValue) { policy in
                    SettingsRowDivider()
                    SelectableOptionRow(
                        title: L10n.multiWindowPolicyTitle(policy, lang: lang),
                        subtitle: L10n.multiWindowPolicyDesc(policy, lang: lang),
                        selected: settingsStore.multiWindowPolicy == policy,
                        accent: Color(red: 0.42, green: 0.56, blue: 0.96)
                    ) {
                        settingsStore.selectWindowPolicy(policy)
                    }
                }
            }

            SettingsSectionLabel(L10n.hostAppsHeader(lang))

            SettingsCardGroup {
                let hostApps = HostAppKind.allCases
                ForEach(Array(hostApps.enumerated()), id: \.element.rawValue) { idx, app in
                    if idx > 0 { SettingsRowDivider() }
                    let installed = installedHosts?.contains(app)
                    HStack(spacing: 12) {
                        HostAppBadgeIcon(hostApp: app, size: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(app.displayName)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                                if let installed {
                                    StatusChip(
                                        text: installed ? L10n.terminalInstalledBadge(lang) : L10n.terminalNotInstalledBadge(lang),
                                        color: installed ? Color(red: 0.28, green: 0.84, blue: 0.62) : Color.white.opacity(0.60)
                                    )
                                }
                            }
                            Text(L10n.hostAppCapabilityDesc(app, lang: lang))
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.5))
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        Toggle(app.displayName, isOn: Binding(
                            get: { settingsStore.isHostAppEnabled(app) },
                            set: { settingsStore.setHostApp(app, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .opacity(installed == false ? 0.9 : 1.0)
                    .id(app.displayName)
                }
            }

            SettingsSectionLabel(L10n.terminalsHeader(lang))

            SettingsCardGroup {
                let apps = TerminalAppKind.allCases
                ForEach(Array(apps.enumerated()), id: \.element.rawValue) { idx, app in
                    if idx > 0 { SettingsRowDivider() }
                    let installed = installedTerminals?.contains(app)
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                                .frame(width: 24, height: 24)
                            Image(systemName: "terminal")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(installed == false ? .white.opacity(0.6) : .white)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(app.displayName)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                                if let installed {
                                    StatusChip(
                                        text: installed ? L10n.terminalInstalledBadge(lang) : L10n.terminalNotInstalledBadge(lang),
                                        color: installed ? Color(red: 0.28, green: 0.84, blue: 0.62) : Color.white.opacity(0.60)
                                    )
                                }
                            }
                            Text(L10n.terminalCapabilityDesc(app, lang: lang))
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.5))
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        Toggle(app.displayName, isOn: Binding(
                            get: { settingsStore.isTerminalEnabled(app) },
                            set: { settingsStore.setTerminal(app, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .opacity(installed == false ? 0.9 : 1.0)
                    .id(app.displayName)
                }
            }
        }
        .task {
            let apps = await IntegrationWorker.shared.installedSources()
            guard !Task.isCancelled else { return }
            installedHosts = apps.hosts
            installedTerminals = apps.terminals
        }
    }
}
