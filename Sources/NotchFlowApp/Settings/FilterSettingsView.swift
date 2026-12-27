import AppKit
import NotchFlowCore
import SwiftUI

struct FilterSettingsView: View {
    @Bindable var settingsStore: SettingsStore
    private var lang: AppLanguage { settingsStore.language }
    @Binding var ignoredCommandsDraft: String
    let cliBinaryPath: String
    let showToast: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSectionLabel(L10n.thresholdsHeader(lang))

            SettingsCardGroup {
                SettingsRow(
                    icon: "stopwatch.fill",
                    title: L10n.terminalThresholdTitle(lang),
                    subtitle: L10n.terminalThresholdDesc(lang)
                ) {
                    Stepper(
                        "\(settingsStore.terminalDurationThresholdSeconds) s",
                        value: $settingsStore.terminalDurationThresholdSeconds,
                        in: 0...15,
                        step: 1
                    )
                    .accessibilityLabel(L10n.terminalThresholdTitle(lang))
                    .font(.system(size: 12, design: .monospaced))
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "sparkles",
                    title: L10n.agentThresholdTitle(lang),
                    subtitle: L10n.agentThresholdDesc(lang)
                ) {
                    Stepper(
                        "\(settingsStore.agentDurationThresholdSeconds) s",
                        value: $settingsStore.agentDurationThresholdSeconds,
                        in: 0...10,
                        step: 1
                    )
                    .accessibilityLabel(L10n.agentThresholdTitle(lang))
                    .font(.system(size: 12, design: .monospaced))
                }

                if let error = settingsStore.shellRefreshError {
                    Text(error).foregroundStyle(.orange)
                }

                SettingsRowDivider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.ignoredCommandsTitle(lang))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                            Text(L10n.ignoredCommandsDesc(lang))
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        Spacer()
                        Button(L10n.resetDefault(lang)) {
                            settingsStore.resetIgnoredCommands()
                            ignoredCommandsDraft = settingsStore.ignoredCommands.joined(separator: ", ")
                            showToast(lang == .zhHans ? "已恢复默认忽略列表" : "Reset ignored commands")
                        }
                        .buttonStyle(RaycastPillButtonStyle())
                    }

                    TextField("ls, cd, git status, vim...", text: $ignoredCommandsDraft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .accessibilityLabel(L10n.ignoredCommandsTitle(lang))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(2...4)
                        .padding(9)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                        )

                    HStack {
                        Spacer()
                        Button(L10n.saveAndSyncShell(lang)) {
                            let parsed = ignoredCommandsDraft
                                .split(whereSeparator: { $0 == "," || $0 == "\n" })
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                            settingsStore.ignoredCommands = parsed
                            ignoredCommandsDraft = parsed.joined(separator: ", ")
                            guard settingsStore.configurationIssue == nil else { return }
                            if settingsStore.canModifyIntegrations {
                                settingsStore.integrations.run(.syncFilters, path: cliBinaryPath, language: lang)
                            } else {
                                showToast(lang == .zhHans ? "已保存过滤规则" : "Filter rules saved")
                            }
                        }
                        .buttonStyle(RaycastPillButtonStyle(emphasized: true))
                        .disabled(settingsStore.integrations.isBusy)
                    }
                    if settingsStore.integrations.lastRequest == .syncFilters, let message = settingsStore.integrations.message {
                        Text(message).font(.callout)
                            .foregroundStyle(settingsStore.integrations.failed ? Color.orange : .secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .id(L10n.ignoredCommandsTitle(lang))
            }

            SettingsSectionLabel(L10n.runtimesHeader(lang))

            SettingsCardGroup {
                let runtimes = SettingsSearchHit.runtimes
                ForEach(Array(runtimes.enumerated()), id: \.element.rawValue) { idx, brand in
                    if idx > 0 { SettingsRowDivider() }
                    HStack(spacing: 12) {
                        PureBrandLogoView(brand: brand, size: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(brand.displayName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                            Text(L10n.brandDesc(brand, lang: lang))
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.5))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Toggle(brand.displayName, isOn: Binding(
                            get: { settingsStore.isBrandEnabled(brand) },
                            set: { settingsStore.setBrand(brand, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .id(brand.displayName)
                }
            }
        }
    }
}
