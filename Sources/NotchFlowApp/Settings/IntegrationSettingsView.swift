import AppKit
import NotchFlowCore
import SwiftUI

struct IntegrationSettingsView: View {
    @Bindable var settingsStore: SettingsStore
    private var lang: AppLanguage { settingsStore.language }
    let store: WorkflowStore
    let cliBinaryPath: String
    @State private var copiedSocket = false

    private var integrations: SettingsIntegrations { settingsStore.integrations }
    private var integrationItems: [IntegrationStatusItem] { integrations.items }
    private var canWrite: Bool { settingsStore.canModifyIntegrations && !integrations.isBusy }

    private func perform(_ request: IntegrationWorker.Request) {
        guard canWrite else { return }
        integrations.run(request, path: cliBinaryPath, language: lang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.integrationsBannerTitle(lang))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(L10n.integrationsBannerDesc(lang))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.58))
                }

                Spacer(minLength: 10)

                HStack(spacing: 8) {
                    Button(L10n.rescanHosts(lang)) {
                        settingsStore.refreshIntegrations(cliBinaryPath: cliBinaryPath, autoConnect: false)
                    }
                    .buttonStyle(RaycastPillButtonStyle())
                    .disabled(integrations.isBusy)

                    Button(L10n.installAll(lang)) { perform(.connectDetected) }
                        .buttonStyle(RaycastPillButtonStyle(emphasized: true))
                        .disabled(!canWrite)
                }
            }
            .padding(15)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.055))
            )

            if integrations.isBusy {
                Text(lang == .zhHans ? "正在检查本机接入…" : "Checking local integrations…")
                    .font(.callout).foregroundStyle(.secondary)
            } else if let message = integrations.message {
                Text(message)
                    .font(.callout).foregroundStyle(integrations.failed ? Color.orange : Color.secondary)
                    .textSelection(.enabled)
            }
            SettingsCardGroup {
                SettingsRow(
                    icon: "wand.and.stars",
                    title: L10n.autoConnectHooksTitle(lang),
                    subtitle: L10n.autoConnectHooksDesc(lang)
                ) {
                    Toggle(L10n.autoConnectHooksTitle(lang), isOn: Binding(
                        get: { settingsStore.autoConnectNativeHooks },
                        set: { newVal in
                            settingsStore.autoConnectNativeHooks = newVal
                            if newVal { settingsStore.refreshIntegrations(cliBinaryPath: cliBinaryPath, autoConnect: true) }
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .disabled(!canWrite)
                }
            }

            SettingsSectionLabel(L10n.nativeAgentsHeader(lang))

            SettingsCardGroup {
                let nativeItems = integrationItems.filter(\.target.isNativeHook)
                ForEach(Array(nativeItems.enumerated()), id: \.element.target.rawValue) { idx, item in
                    if idx > 0 { SettingsRowDivider() }
                    nativeAgentIntegrationRow(item).id(L10n.targetTitle(item.target, lang: lang))
                }
            }

            if let zshItem = integrationItems.first(where: { $0.target == .iterm2Zsh }) {
                SettingsSectionLabel(L10n.shellHookHeader(lang))

                SettingsCardGroup {
                    shellHookIntegrationRow(zshItem).id(L10n.targetTitle(zshItem.target, lang: lang))
                }
            }

            SettingsSectionLabel(L10n.protocolHeader(lang))

            SettingsCardGroup {
                SettingsRow(
                    icon: "bolt.horizontal.circle.fill",
                    title: L10n.socketStatusTitle(lang),
                    subtitle: store.lastError == nil ? store.socketStatus : NotchFlowIPC.defaultSocketPath
                ) {
                    HStack(spacing: 8) {
                        if let _ = store.lastError {
                            StatusChip(text: lang == .zhHans ? "未连接" : "Offline", color: .orange)
                        } else {
                            StatusChip(text: "v\(NotchFlowIPC.protocolVersion)", color: .mint)
                        }
                        Button(copiedSocket ? L10n.copied(lang) : L10n.copyPath(lang)) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(NotchFlowIPC.defaultSocketPath, forType: .string)
                            copiedSocket = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                copiedSocket = false
                            }
                        }
                        .buttonStyle(RaycastPillButtonStyle())
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "terminal",
                    title: L10n.cliBinaryTitle(lang),
                    subtitle: IntegrationManager.cliLinkPath
                ) {
                    Button(L10n.installCLILink(lang)) { perform(.syncCLI) }
                        .buttonStyle(RaycastPillButtonStyle())
                        .disabled(!canWrite)
                }
            }
        }
    }

    @ViewBuilder
    private func nativeAgentIntegrationRow(_ item: IntegrationStatusItem) -> some View {
        let brand = brandKind(for: item.target)
        HStack(spacing: 12) {
            hookTargetIcon(item.target)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(L10n.targetTitle(item.target, lang: lang))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                    StatusChip(
                        text: item.installed
                            ? (item.target == .deepseek ? (lang == .zhHans ? "插件已生成" : "Bundle ready") : L10n.installedBadge(lang))
                            : (item.detected ? L10n.detectedBadge(lang) : L10n.notFoundBadge(lang)),
                        color: item.installed
                            ? Color(red: 0.28, green: 0.84, blue: 0.62)
                            : (item.detected ? Color(red: 0.96, green: 0.72, blue: 0.26) : Color.white.opacity(0.32))
                    )
                }
                Text(L10n.targetDesc(item.target, lang: lang))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
                if item.installed {
                    Text(item.receiptSummary(chinese: lang == .zhHans))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.target == .deepseek {
                        Text("dsh plugin --profile <name> add ~/.local/share/notchflow/dsh")
                            .font(.system(size: 10, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }

            Spacer(minLength: 8)

            Button(item.installed ? L10n.disconnectAction(lang) : L10n.connectAction(lang)) {
                perform(.connect(item.target, !item.installed))
            }
            .buttonStyle(RaycastPillButtonStyle(emphasized: !item.installed && item.detected))
            .disabled(!canWrite || (!item.detected && !item.installed))

            if let brand {
                HStack(spacing: 5) {
                    Text(L10n.showInIslandLabel(lang))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                    Toggle(brand.displayName + " " + L10n.showInIslandLabel(lang), isOn: Binding(
                        get: { settingsStore.isBrandEnabled(brand) },
                        set: { settingsStore.setBrand(brand, enabled: $0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .opacity(item.detected || item.installed ? 1.0 : 0.8)
    }

    private func shellHookIntegrationRow(_ item: IntegrationStatusItem) -> some View {
        HStack(spacing: 12) {
            hookTargetIcon(item.target)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(L10n.targetTitle(item.target, lang: lang))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                    if !item.detected {
                        StatusChip(
                            text: L10n.notFoundBadge(lang),
                            color: Color.white.opacity(0.32)
                        )
                    }
                }
                Text(L10n.targetDesc(item.target, lang: lang))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)

            }

            Spacer(minLength: 8)

            StatusChip(
                text: item.installed
                    ? L10n.installedBadge(lang)
                    : (item.detected ? L10n.detectedBadge(lang) : L10n.notInstalledBadge(lang)),
                color: item.installed
                    ? Color(red: 0.28, green: 0.84, blue: 0.62)
                    : (item.detected ? Color(red: 0.96, green: 0.72, blue: 0.26) : Color.white.opacity(0.32))
            )

            Toggle(L10n.targetTitle(item.target, lang: lang), isOn: Binding(
                get: { item.installed },
                set: { perform(.connect(item.target, $0)) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .disabled(!canWrite || (!item.detected && !item.installed))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .opacity(item.detected || item.installed ? 1.0 : 0.8)
    }

    private func brandKind(for target: IntegrationTarget) -> BrandKind? {
        switch target {
        case .iterm2Zsh: return nil
        case .grok, .grokDesktop: return .grok
        case .deepseek: return .deepseek
        case .claude: return .claude
        case .pi: return .pi
        case .antigravity: return .antigravity
        case .codex: return .codex
        }
    }

    @ViewBuilder
    private func hookTargetIcon(_ target: IntegrationTarget) -> some View {
        switch target {
        case .iterm2Zsh:
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 24, height: 24)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        case .deepseek:
            PureBrandLogoView(brand: .deepseek, size: 24)
        case .grok, .grokDesktop:
            PureBrandLogoView(brand: .grok, size: 24)
        case .claude:
            PureBrandLogoView(brand: .claude, size: 24)
        case .pi:
            PureBrandLogoView(brand: .pi, size: 24)
        case .antigravity:
            PureBrandLogoView(brand: .antigravity, size: 24)
        case .codex:
            PureBrandLogoView(brand: .codex, size: 24)
        }
    }
}
