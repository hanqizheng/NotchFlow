import AppKit
import NotchFlowCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case sourcesSync
    case agentsHooks
    case filters
    case shortcuts
    case general

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .sourcesSync: return "macwindow.on.rectangle"
        case .agentsHooks: return "point.3.connected.trianglepath.dotted"
        case .filters: return "line.3.horizontal.decrease.circle.fill"
        case .shortcuts: return "command"
        case .general: return "gearshape.fill"
        }
    }

    var iconColor: Color {
        switch self {
        case .sourcesSync: return Color(red: 0.92, green: 0.34, blue: 0.32)
        case .agentsHooks: return Color(red: 0.24, green: 0.62, blue: 0.98)
        case .filters: return Color(red: 0.94, green: 0.60, blue: 0.22)
        case .shortcuts: return Color(red: 0.56, green: 0.44, blue: 0.96)
        case .general: return Color(red: 0.48, green: 0.52, blue: 0.58)
        }
    }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .sourcesSync: return L10n.sectionSourcesSync(lang)
        case .agentsHooks: return L10n.sectionAgentsHooks(lang)
        case .filters: return L10n.sectionFilters(lang)
        case .shortcuts: return L10n.sectionShortcuts(lang)
        case .general: return L10n.sectionGeneral(lang)
        }
    }
}

// MARK: - Raycast-Style Settings Window Controller

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: WorkflowStore
    private let cliBinaryPath: String

    init(store: WorkflowStore, cliBinaryPath: String) {
        self.store = store
        self.cliBinaryPath = cliBinaryPath
    }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = SettingsRootView(
            store: store,
            settingsStore: store.settingsStore,
            cliBinaryPath: cliBinaryPath
        )

        let hosting = NSHostingView(rootView: contentView)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.settingsWindowTitle(store.settingsStore.language)
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.appearance = NSAppearance(named: .darkAqua)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.contentView = hosting
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self

        self.window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {}
}

// MARK: - Root Settings View (Raycast Dark Split Layout)

struct SettingsRootView: View {
    let store: WorkflowStore
    @Bindable var settingsStore: SettingsStore
    let cliBinaryPath: String

    @State private var selectedSection: SettingsSection = .sourcesSync
    @State private var searchText: String = ""
    @State private var integrationItems: [IntegrationStatusItem] = IntegrationManager.statusAll()
    @State private var launchAtLoginStatus: LaunchAtLoginStatus = LaunchAtLoginManager.currentStatus()
    @State private var ignoredCommandsDraft: String = ""
    @State private var toastMessage: String?
    @State private var copiedSocket = false

    private var lang: AppLanguage { settingsStore.language }

    private var filteredSections: [SettingsSection] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return SettingsSection.allCases }
        return SettingsSection.allCases.filter { sec in
            sec.title(lang: lang).lowercased().contains(q)
                || sec.rawValue.lowercased().contains(q)
                || (sec == .sourcesSync && (q.contains("term") || q.contains("iterm") || q.contains("ghostty") || q.contains("wez") || q.contains("kitty") || q.contains("warp") || q.contains("orca") || q.contains("cursor") || q.contains("vscode") || q.contains("windsurf") || q.contains("zed") || q.contains("ade") || q.contains("host") || q.contains("window") || q.contains("tab") || q.contains("窗口") || q.contains("宿主") || q.contains("标签") || q.contains("模式") || q.contains("同步")))
                || (sec == .agentsHooks && (q.contains("hook") || q.contains("agent") || q.contains("claude") || q.contains("grok") || q.contains("pi") || q.contains("codex") || q.contains("antigravity") || q.contains("socket") || q.contains("ipc") || q.contains("cli") || q.contains("zsh") || q.contains("接入") || q.contains("协议")))
                || (sec == .filters && (q.contains("filter") || q.contains("ignore") || q.contains("threshold") || q.contains("brand") || q.contains("node") || q.contains("rust") || q.contains("go") || q.contains("deepseek") || q.contains("过滤") || q.contains("忽略") || q.contains("阈值") || q.contains("运行时")))
                || (sec == .shortcuts && (q.contains("hot") || q.contains("key") || q.contains("shortcut") || q.contains("expand") || q.contains("jump") || q.contains("switch") || q.contains("快捷") || q.contains("展开") || q.contains("跳转") || q.contains("切换")))
                || (sec == .general && (q.contains("lang") || q.contains("login") || q.contains("hover") || q.contains("history") || q.contains("dismiss") || q.contains("开机") || q.contains("悬停") || q.contains("保留") || q.contains("历史") || q.contains("通用") || q.contains("交互")))
        }
    }

    var body: some View {
        ZStack {
            SettingsWindowBackdropView()
                .ignoresSafeArea()

            HStack(spacing: 0) {
                sidebarContainer
                    .frame(width: 236)

                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        Color.black.opacity(0.46)
                            .ignoresSafeArea()
                    )
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.white.opacity(0.065))
                            .frame(width: 1)
                            .ignoresSafeArea()
                    }
            }
        }
        .ignoresSafeArea(.all, edges: .top)
        .preferredColorScheme(.dark)
        .frame(minWidth: 800, minHeight: 580)
        .onAppear {
            launchAtLoginStatus = LaunchAtLoginManager.currentStatus()
            ignoredCommandsDraft = settingsStore.ignoredCommands.joined(separator: ", ")
            scanAndAutoConnectIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLoginStatus = LaunchAtLoginManager.currentStatus()
        }
    }

    private var sidebarContainer: some View {
        sidebar
            .background(
                Color.black.opacity(0.18)
                    .ignoresSafeArea()
            )
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
                .frame(height: 36)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))

                TextField(L10n.searchPlaceholder(lang), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .modifier(LiquidGlassCapsuleModifier(fallbackOpacity: 0.08))
            .padding(.horizontal, 12)

            HStack(spacing: 10) {
                let appIcon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text("NotchFlow")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(L10n.menuActiveSummary(active: store.activeWorkflows.count, running: store.runningCount, lang: lang))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(filteredSections) { section in
                    sidebarRow(section)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            HStack(spacing: 4) {
                ForEach(AppLanguage.allCases, id: \.self) { option in
                    let active = settingsStore.language == option
                    Button {
                        settingsStore.language = option
                    } label: {
                        Text(option == .zhHans ? "中文" : "EN")
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .white : .white.opacity(0.58))
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(
                                Capsule()
                                    .fill(active ? Color.white.opacity(0.16) : Color.clear)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .modifier(LiquidGlassCapsuleModifier(fallbackOpacity: 0.06))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    private func sidebarRow(_ section: SettingsSection) -> some View {
        let isSelected = selectedSection == section
        return Button {
            selectedSection = section
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(section.iconColor)
                        .frame(width: 22, height: 22)
                    Image(systemName: section.iconName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Text(section.title(lang: lang))
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.82))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                if section == .agentsHooks {
                    let count = integrationItems.filter(\.installed).count
                    Text("\(count)/\(integrationItems.count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(isSelected ? .white.opacity(0.85) : .white.opacity(0.45))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(Color.white.opacity(isSelected ? 0.14 : 0.07))
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.white.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail Header & Scrollable Content

    private var detailPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(selectedSection.title(lang: lang))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)

                if let toastMessage {
                    Text(toastMessage)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(red: 0.34, green: 0.86, blue: 0.64))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(Color(red: 0.34, green: 0.86, blue: 0.64).opacity(0.14))
                        )
                        .transition(.opacity)
                }

                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 14)

            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 1)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedSection {
                    case .sourcesSync:
                        sourcesSyncContent
                    case .agentsHooks:
                        agentsHooksContent
                    case .filters:
                        filtersContent
                    case .shortcuts:
                        shortcutsContent
                    case .general:
                        generalContent
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
            }
        }
    }

    // MARK: - Section 1: Sources & Sync (Sync Mode + Multi-Window + ADE Hosts + Terminals)

    private var sourcesSyncContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCardGroup {
                SettingsRow(
                    icon: "macwindow.on.rectangle",
                    iconBg: Color(red: 0.92, green: 0.34, blue: 0.32),
                    title: L10n.terminalTrackingTitle(lang),
                    subtitle: L10n.terminalTrackingDesc(lang)
                ) {
                    Toggle("", isOn: $settingsStore.terminalTrackingEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "arrow.triangle.2.circlepath",
                    iconBg: Color(red: 0.22, green: 0.72, blue: 0.62),
                    title: L10n.syncTabsOnLaunchTitle(lang),
                    subtitle: L10n.syncTabsOnLaunchDesc(lang)
                ) {
                    HStack(spacing: 8) {
                        Button(L10n.syncNow(lang)) {
                            let added = store.syncExistingITermTabs()
                            showToast(
                                lang == .zhHans
                                    ? (added > 0 ? "已同步 \(added) 个会话标签" : "当前会话均已同步")
                                    : (added > 0 ? "Synced \(added) sessions" : "All sessions synced")
                            )
                        }
                        .buttonStyle(RaycastPillButtonStyle())

                        Toggle("", isOn: $settingsStore.syncExistingTerminalTabsOnLaunch)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                    }
                }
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
                    iconBg: Color(red: 0.42, green: 0.56, blue: 0.96),
                    title: L10n.windowAutomationTitle(lang),
                    subtitle: L10n.windowAutomationDesc(lang)
                ) {
                    Toggle("", isOn: $settingsStore.enableWindowAutomation)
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
                        settingsStore.multiWindowPolicy = policy
                        if policy != .flattenAll && !settingsStore.enableWindowAutomation {
                            settingsStore.enableWindowAutomation = true
                        }
                    }
                }
            }

            SettingsSectionLabel(L10n.hostAppsHeader(lang))

            SettingsCardGroup {
                let hostApps = HostAppKind.allCases
                ForEach(Array(hostApps.enumerated()), id: \.element.rawValue) { idx, app in
                    if idx > 0 { SettingsRowDivider() }
                    let installed = app.isInstalledOnSystem
                    HStack(spacing: 12) {
                        HostAppBadgeIcon(hostApp: app, size: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(app.displayName)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                                StatusChip(
                                    text: installed ? L10n.terminalInstalledBadge(lang) : L10n.terminalNotInstalledBadge(lang),
                                    color: installed ? Color(red: 0.28, green: 0.84, blue: 0.62) : Color.white.opacity(0.32)
                                )
                            }
                            Text(L10n.hostAppCapabilityDesc(app, lang: lang))
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.5))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Toggle("", isOn: Binding(
                            get: { settingsStore.isHostAppEnabled(app) },
                            set: { settingsStore.setHostApp(app, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .opacity(installed ? 1.0 : 0.62)
                }
            }

            SettingsSectionLabel(L10n.terminalsHeader(lang))

            SettingsCardGroup {
                let apps = TerminalAppKind.allCases
                ForEach(Array(apps.enumerated()), id: \.element.rawValue) { idx, app in
                    if idx > 0 { SettingsRowDivider() }
                    let installed = app.isInstalledOnSystem
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                                .frame(width: 24, height: 24)
                            Image(systemName: "terminal")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(installed ? .white : .white.opacity(0.4))
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(app.displayName)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                                StatusChip(
                                    text: installed ? L10n.terminalInstalledBadge(lang) : L10n.terminalNotInstalledBadge(lang),
                                    color: installed ? Color(red: 0.28, green: 0.84, blue: 0.62) : Color.white.opacity(0.32)
                                )
                            }
                            Text(L10n.terminalCapabilityDesc(app, lang: lang))
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.5))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Toggle("", isOn: Binding(
                            get: { settingsStore.isTerminalEnabled(app) },
                            set: { settingsStore.setTerminal(app, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .opacity(installed ? 1.0 : 0.62)
                }
            }
        }
    }

    // MARK: - Section 2: Agents & Hooks (Unified Agent Onboarding + Visibility + Zsh + IPC)

    private var agentsHooksContent: some View {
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
                        scanAndAutoConnectIfNeeded(forceToast: true)
                    }
                    .buttonStyle(RaycastPillButtonStyle())

                    Button(L10n.installAll(lang)) {
                        do {
                            let logs = try IntegrationManager.installDetectedAll(cliBinaryPath: cliBinaryPath)
                            refreshIntegrations()
                            showToast(lang == .zhHans ? "已接入 \(logs.count) 项环境" : "Connected \(logs.count) detected")
                        } catch {
                            showToast(error.localizedDescription)
                        }
                    }
                    .buttonStyle(RaycastPillButtonStyle(emphasized: true))
                }
            }
            .padding(15)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.055))
            )

            SettingsCardGroup {
                SettingsRow(
                    icon: "wand.and.stars",
                    iconBg: Color(red: 0.36, green: 0.56, blue: 0.98),
                    title: L10n.autoConnectHooksTitle(lang),
                    subtitle: L10n.autoConnectHooksDesc(lang)
                ) {
                    Toggle("", isOn: Binding(
                        get: { settingsStore.autoConnectNativeHooks },
                        set: { newVal in
                            settingsStore.autoConnectNativeHooks = newVal
                            if newVal {
                                scanAndAutoConnectIfNeeded(forceToast: true)
                            }
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
            }

            SettingsSectionLabel(L10n.nativeAgentsHeader(lang))

            SettingsCardGroup {
                let nativeItems = integrationItems.filter(\.target.isNativeHook)
                ForEach(Array(nativeItems.enumerated()), id: \.element.target.rawValue) { idx, item in
                    if idx > 0 { SettingsRowDivider() }
                    nativeAgentIntegrationRow(item)
                }
            }

            if let zshItem = integrationItems.first(where: { $0.target == .iterm2Zsh }) {
                SettingsSectionLabel(L10n.shellHookHeader(lang))

                SettingsCardGroup {
                    shellHookIntegrationRow(zshItem)
                }
            }

            SettingsSectionLabel(L10n.protocolHeader(lang))

            SettingsCardGroup {
                SettingsRow(
                    icon: "bolt.horizontal.circle.fill",
                    iconBg: Color(red: 0.16, green: 0.70, blue: 0.90),
                    title: L10n.socketStatusTitle(lang),
                    subtitle: NotchFlowIPC.defaultSocketPath
                ) {
                    HStack(spacing: 8) {
                        StatusChip(
                            text: "v\(NotchFlowIPC.protocolVersion)",
                            color: Color(red: 0.28, green: 0.84, blue: 0.62)
                        )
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
                    iconBg: Color(red: 0.40, green: 0.46, blue: 0.56),
                    title: L10n.cliBinaryTitle(lang),
                    subtitle: IntegrationManager.cliLinkPath
                ) {
                    Button(L10n.installCLILink(lang)) {
                        do {
                            try IntegrationManager.ensureCLISymlink(targetBinaryPath: cliBinaryPath)
                            showToast(lang == .zhHans ? "已同步 CLI 链接" : "Synced CLI link")
                        } catch {
                            showToast(error.localizedDescription)
                        }
                    }
                    .buttonStyle(RaycastPillButtonStyle())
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
                            ? L10n.installedBadge(lang)
                            : (item.detected ? L10n.detectedBadge(lang) : L10n.notFoundBadge(lang)),
                        color: item.installed
                            ? Color(red: 0.28, green: 0.84, blue: 0.62)
                            : (item.detected ? Color(red: 0.96, green: 0.72, blue: 0.26) : Color.white.opacity(0.32))
                    )
                }
                Text(L10n.targetDesc(item.target, lang: lang))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            Button(item.installed ? L10n.disconnectAction(lang) : L10n.connectAction(lang)) {
                do {
                    if item.installed {
                        _ = try IntegrationManager.uninstall(target: item.target)
                    } else {
                        _ = try IntegrationManager.install(target: item.target, cliBinaryPath: cliBinaryPath)
                    }
                    refreshIntegrations()
                    showToast(item.installed ? L10n.notInstalledBadge(lang) : L10n.installedBadge(lang))
                } catch {
                    showToast(error.localizedDescription)
                }
            }
            .buttonStyle(RaycastPillButtonStyle(emphasized: !item.installed && item.detected))
            .disabled(!item.detected && !item.installed)

            if let brand {
                HStack(spacing: 5) {
                    Text(L10n.showInIslandLabel(lang))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                    Toggle("", isOn: Binding(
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
        .opacity(item.detected || item.installed ? 1.0 : 0.55)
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
                    .lineLimit(1)
                    .truncationMode(.tail)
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

            Toggle("", isOn: Binding(
                get: { item.installed },
                set: { shouldInstall in
                    do {
                        if shouldInstall {
                            _ = try IntegrationManager.install(target: item.target, cliBinaryPath: cliBinaryPath)
                        } else {
                            _ = try IntegrationManager.uninstall(target: item.target)
                        }
                        refreshIntegrations()
                        showToast(shouldInstall ? L10n.installedBadge(lang) : L10n.notInstalledBadge(lang))
                    } catch {
                        showToast(error.localizedDescription)
                    }
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .disabled(!item.detected && !item.installed)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .opacity(item.detected || item.installed ? 1.0 : 0.55)
    }

    // MARK: - Section 3: Filtering (Thresholds + Ignored Commands + Non-Native Runtimes)

    private var filtersContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSectionLabel(L10n.thresholdsHeader(lang))

            SettingsCardGroup {
                SettingsRow(
                    icon: "stopwatch.fill",
                    iconBg: Color(red: 0.36, green: 0.68, blue: 0.34),
                    title: L10n.terminalThresholdTitle(lang),
                    subtitle: L10n.terminalThresholdDesc(lang)
                ) {
                    Stepper(
                        "\(settingsStore.terminalDurationThresholdSeconds) s",
                        value: $settingsStore.terminalDurationThresholdSeconds,
                        in: 0...15,
                        step: 1
                    )
                    .font(.system(size: 12, design: .monospaced))
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "sparkles",
                    iconBg: Color(red: 0.54, green: 0.44, blue: 0.96),
                    title: L10n.agentThresholdTitle(lang),
                    subtitle: L10n.agentThresholdDesc(lang)
                ) {
                    Stepper(
                        "\(settingsStore.agentDurationThresholdSeconds) s",
                        value: $settingsStore.agentDurationThresholdSeconds,
                        in: 0...10,
                        step: 1
                    )
                    .font(.system(size: 12, design: .monospaced))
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
                            do {
                                if integrationItems.first(where: { $0.target == .iterm2Zsh })?.installed == true {
                                    _ = try IntegrationManager.install(target: .iterm2Zsh, cliBinaryPath: cliBinaryPath)
                                    refreshIntegrations()
                                }
                                showToast(lang == .zhHans ? "已保存过滤规则" : "Saved filter rules")
                            } catch {
                                showToast(error.localizedDescription)
                            }
                        }
                        .buttonStyle(RaycastPillButtonStyle(emphasized: true))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }

            SettingsSectionLabel(L10n.runtimesHeader(lang))

            SettingsCardGroup {
                let runtimes: [BrandKind] = [.deepseek, .node, .go, .rust, .terminal]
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

                        Toggle("", isOn: Binding(
                            get: { settingsStore.isBrandEnabled(brand) },
                            set: { settingsStore.setBrand(brand, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    // MARK: - Section 4: Global Shortcuts

    private var shortcutsContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                SettingsSectionLabel(L10n.shortcutsHeader(lang))
                Spacer()
                Button(L10n.resetAllShortcuts(lang)) {
                    settingsStore.resetAllShortcuts()
                    showToast(L10n.resetAllShortcutsToast(lang))
                }
                .buttonStyle(RaycastPillButtonStyle())
            }

            SettingsCardGroup {
                SettingsRow(
                    icon: "command",
                    iconBg: Color(red: 0.56, green: 0.44, blue: 0.96),
                    title: L10n.globalShortcutTitle(lang),
                    subtitle: L10n.globalShortcutDesc(lang)
                ) {
                    HStack(spacing: 8) {
                        ShortcutRecorderButton(
                            binding: $settingsStore.toggleShortcut,
                            language: lang
                        )
                        Button(L10n.resetDefault(lang)) {
                            settingsStore.resetShortcut()
                        }
                        .buttonStyle(RaycastPillButtonStyle())
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "arrow.up.left.and.arrow.down.right",
                    iconBg: Color(red: 0.24, green: 0.66, blue: 0.98),
                    title: L10n.expandShortcutTitle(lang),
                    subtitle: L10n.expandShortcutDesc(lang)
                ) {
                    HStack(spacing: 8) {
                        ShortcutRecorderButton(
                            binding: $settingsStore.expandShortcut,
                            language: lang
                        )
                        Button(L10n.resetDefault(lang)) {
                            settingsStore.resetExpandShortcut()
                        }
                        .buttonStyle(RaycastPillButtonStyle())
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "arrow.up.forward.app.fill",
                    iconBg: Color(red: 0.28, green: 0.78, blue: 0.54),
                    title: L10n.jumpShortcutTitle(lang),
                    subtitle: L10n.jumpShortcutDesc(lang)
                ) {
                    HStack(spacing: 8) {
                        ShortcutRecorderButton(
                            binding: $settingsStore.jumpShortcut,
                            language: lang
                        )
                        Button(L10n.resetDefault(lang)) {
                            settingsStore.resetJumpShortcut()
                        }
                        .buttonStyle(RaycastPillButtonStyle())
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "rectangle.stack",
                    iconBg: Color(red: 0.92, green: 0.56, blue: 0.22),
                    title: L10n.switchTabShortcutTitle(lang),
                    subtitle: L10n.switchTabShortcutDesc(lang)
                ) {
                    HStack(spacing: 6) {
                        ShortcutRecorderButton(
                            binding: $settingsStore.switchTabPrevShortcut,
                            language: lang
                        )
                        ShortcutRecorderButton(
                            binding: $settingsStore.switchTabNextShortcut,
                            language: lang
                        )
                        Button(L10n.resetDefault(lang)) {
                            settingsStore.resetSwitchTabShortcuts()
                        }
                        .buttonStyle(RaycastPillButtonStyle())
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "macwindow.on.rectangle",
                    iconBg: Color(red: 0.42, green: 0.56, blue: 0.96),
                    title: L10n.switchWindowShortcutTitle(lang),
                    subtitle: L10n.switchWindowShortcutDesc(lang)
                ) {
                    HStack(spacing: 6) {
                        ShortcutRecorderButton(
                            binding: $settingsStore.switchWindowPrevShortcut,
                            language: lang
                        )
                        ShortcutRecorderButton(
                            binding: $settingsStore.switchWindowNextShortcut,
                            language: lang
                        )
                        Button(L10n.resetDefault(lang)) {
                            settingsStore.resetSwitchWindowShortcuts()
                        }
                        .buttonStyle(RaycastPillButtonStyle())
                    }
                }
            }
        }
    }

    // MARK: - Section 5: General & Island Interaction

    private var generalContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSectionLabel(L10n.generalSystemHeader(lang))

            SettingsCardGroup {
                SettingsRow(
                    icon: "power.circle.fill",
                    iconBg: Color(red: 0.24, green: 0.74, blue: 0.44),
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

                        Toggle("", isOn: Binding(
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
                    iconBg: Color(red: 0.20, green: 0.62, blue: 0.96),
                    title: L10n.islandDisplayTitle(lang),
                    subtitle: L10n.islandDisplayDesc(lang)
                ) {
                    Toggle("", isOn: $settingsStore.islandEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
            }

            SettingsSectionLabel(L10n.generalInteractionHeader(lang))

            SettingsCardGroup {
                SettingsRow(
                    icon: "arrow.triangle.swap",
                    iconBg: Color(red: 0.16, green: 0.72, blue: 0.90),
                    title: L10n.autoFocusTitle(lang),
                    subtitle: L10n.autoFocusDesc(lang)
                ) {
                    Toggle("", isOn: $settingsStore.autoFocusRunningWorkflow)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "cursorarrow.motionlines",
                    iconBg: Color(red: 0.92, green: 0.56, blue: 0.22),
                    title: L10n.hoverExpandTitle(lang),
                    subtitle: L10n.hoverExpandDesc(lang)
                ) {
                    Toggle("", isOn: $settingsStore.hoverToExpand)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                if settingsStore.hoverToExpand {
                    SettingsRowDivider()

                    SettingsRow(
                        icon: "timer",
                        iconBg: Color(red: 0.48, green: 0.52, blue: 0.58),
                        title: L10n.hoverDelayTitle(lang),
                        subtitle: "\(settingsStore.hoverExpandDelayMs) ms"
                    ) {
                        HStack(spacing: 8) {
                            Slider(
                                value: Binding(
                                    get: { Double(settingsStore.hoverExpandDelayMs) },
                                    set: { settingsStore.hoverExpandDelayMs = Int($0.rounded()) }
                                ),
                                in: 60...400,
                                step: 20
                            )
                            .frame(width: 130)

                            Text("\(settingsStore.hoverExpandDelayMs)ms")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.75))
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "pin.fill",
                    iconBg: Color(red: 0.94, green: 0.64, blue: 0.22),
                    title: L10n.retainCompletedTitle(lang),
                    subtitle: L10n.retainCompletedDesc(lang)
                ) {
                    Toggle("", isOn: $settingsStore.retainCompletedWorkflows)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                if !settingsStore.retainCompletedWorkflows {
                    SettingsRowDivider()

                    SettingsRow(
                        icon: "hourglass",
                        iconBg: Color(red: 0.58, green: 0.46, blue: 0.94),
                        title: L10n.autoDismissDelayTitle(lang),
                        subtitle: "\(Int(settingsStore.defaultAutoDismissSeconds))s"
                    ) {
                        Stepper(
                            "\(Int(settingsStore.defaultAutoDismissSeconds)) s",
                            value: $settingsStore.defaultAutoDismissSeconds,
                            in: 2...30,
                            step: 1
                        )
                        .font(.system(size: 12, design: .monospaced))
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    icon: "clock.arrow.circlepath",
                    iconBg: Color(red: 0.34, green: 0.72, blue: 0.88),
                    title: L10n.historyLimitTitle(lang),
                    subtitle: "\(settingsStore.maxHistoryCount)"
                ) {
                    Stepper(
                        "\(settingsStore.maxHistoryCount)",
                        value: $settingsStore.maxHistoryCount,
                        in: 5...50,
                        step: 5
                    )
                    .font(.system(size: 12, design: .monospaced))
                }
            }
        }
    }

    private func brandKind(for target: IntegrationTarget) -> BrandKind? {
        switch target {
        case .iterm2Zsh: return nil
        case .grok: return .grok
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
                    .fill(Color(red: 0.18, green: 0.62, blue: 0.92))
                    .frame(width: 24, height: 24)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
        case .grok:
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

    private func refreshIntegrations() {
        integrationItems = IntegrationManager.statusAll()
    }

    private func scanAndAutoConnectIfNeeded(forceToast: Bool = false) {
        if settingsStore.autoConnectNativeHooks {
            let newlyConnected = (try? IntegrationManager.autoConnectDetectedNativeHooks(cliBinaryPath: cliBinaryPath)) ?? []
            refreshIntegrations()
            if !newlyConnected.isEmpty {
                let names = newlyConnected.map(\.rawValue).joined(separator: ", ")
                showToast(lang == .zhHans ? "已自动接入: \(names)" : "Auto-connected: \(names)")
            } else if forceToast {
                let detectedCount = integrationItems.filter(\.detected).count
                showToast(lang == .zhHans ? "检测到 \(detectedCount) 项环境" : "Detected \(detectedCount)")
            }
        } else {
            refreshIntegrations()
            if forceToast {
                let detectedCount = integrationItems.filter(\.detected).count
                showToast(lang == .zhHans ? "检测到 \(detectedCount) 项环境" : "Detected \(detectedCount)")
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            toastMessage = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation(.easeInOut(duration: 0.25)) {
                if toastMessage == text {
                    toastMessage = nil
                }
            }
        }
    }
}

// MARK: - Native Liquid Glass (macOS 26+) & Translucent Backdrop Components

private struct SettingsWindowBackdropView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        view.autoresizingMask = [.width, .height]
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct LiquidGlassCapsuleModifier: ViewModifier {
    var fallbackOpacity: Double = 0.08
    var interactive: Bool = false

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if interactive {
                content.glassEffect(.regular.interactive(), in: .capsule)
            } else {
                content.glassEffect(.regular, in: .capsule)
            }
        } else {
            content.background(
                Capsule()
                    .fill(Color.white.opacity(fallbackOpacity))
            )
        }
        #else
        content.background(
            Capsule()
                .fill(Color.white.opacity(fallbackOpacity))
        )
        #endif
    }
}

private struct SettingsSectionLabel: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(0.6))
            .padding(.leading, 4)
            .padding(.bottom, -6)
    }
}

private struct SettingsCardGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
    }
}

private struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.06))
            .frame(height: 1)
            .padding(.leading, 50)
    }
}

private struct SelectableOptionRow: View {
    let title: String
    let subtitle: String
    let selected: Bool
    let accent: Color
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(selected ? accent.opacity(0.22) : Color.white.opacity(0.08))
                        .frame(width: 20, height: 20)
                    if selected {
                        Circle()
                            .fill(accent)
                            .frame(width: 9, height: 9)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(selected ? Color.white.opacity(0.04) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsRow<Accessory: View>: View {
    let icon: String
    let iconBg: Color
    let title: String
    let subtitle: String
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(iconBg)
                    .frame(width: 24, height: 24)
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 10)

            accessory()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

private struct StatusChip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                Capsule().fill(color.opacity(0.14))
            )
    }
}

private struct RaycastPillButtonStyle: ButtonStyle {
    var emphasized: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(configuration.isPressed ? 0.72 : 0.94))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            label
                .glassEffect(
                    emphasized
                        ? .regular.tint(Color.white.opacity(0.14)).interactive()
                        : .regular.interactive(),
                    in: .capsule
                )
        } else {
            label
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            emphasized
                                ? Color.white.opacity(configuration.isPressed ? 0.22 : 0.16)
                                : Color.white.opacity(configuration.isPressed ? 0.16 : 0.10)
                        )
                )
        }
        #else
        label
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        emphasized
                            ? Color.white.opacity(configuration.isPressed ? 0.22 : 0.16)
                            : Color.white.opacity(configuration.isPressed ? 0.16 : 0.10)
                    )
            )
        #endif
    }
}

// MARK: - Interactive Shortcut Recorder

private struct ShortcutRecorderButton: View {
    @Binding var binding: ShortcutBinding
    let language: AppLanguage
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopRecording()
            } else {
                startRecording()
            }
        } label: {
            Text(isRecording ? L10n.recordingPrompt(language) : binding.displayLabel)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(isRecording ? Color(red: 0.34, green: 0.80, blue: 1.0) : .white)
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isRecording ? Color(red: 0.24, green: 0.62, blue: 0.98).opacity(0.22) : Color.white.opacity(0.12))
                )
        }
        .buttonStyle(.plain)
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            if let captured = GlobalHotKeyManager.binding(from: event) {
                binding = captured
                stopRecording()
                return nil
            }
            return event
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
