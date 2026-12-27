import AppKit
import NotchFlowCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case attention
    case sourcesSync
    case agentsHooks
    case filters
    case shortcuts
    case general

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .attention: return "bell.badge"
        case .sourcesSync: return "macwindow.on.rectangle"
        case .agentsHooks: return "point.3.connected.trianglepath.dotted"
        case .filters: return "line.3.horizontal.decrease.circle.fill"
        case .shortcuts: return "command"
        case .general: return "gearshape.fill"
        }
    }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .attention: return lang == .zhHans ? "提醒与隐私" : "Alerts & Privacy"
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

    func windowDidBecomeKey(_ notification: Notification) {
        store.settingsStore.reloadIfChanged()
        store.settingsStore.refreshIntegrations(cliBinaryPath: cliBinaryPath, autoConnect: false)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

// MARK: - Root Settings View (Raycast Dark Split Layout)

struct SettingsRootView: View {
    let store: WorkflowStore
    @Bindable var settingsStore: SettingsStore
    let cliBinaryPath: String

    @State private var searchText: String = ""
    @State private var ignoredCommandsDraft: String = ""
    @State private var toastMessage: String?
    @State private var searchTarget: SettingsSearchHit?
    private var lang: AppLanguage { settingsStore.language }
    private var zh: Bool { lang == .zhHans }
    private var searchHits: [SettingsSearchHit] { SettingsSearchHit.matches(searchText, language: lang) }
    private var integrationItems: [IntegrationStatusItem] { settingsStore.integrations.items }

    private func open(_ hit: SettingsSearchHit) {
        settingsStore.selectedSection = hit.section
        searchText = ""
        searchTarget = hit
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
        .onChange(of: settingsStore.ignoredCommands, initial: true) { old, new in
            if ignoredCommandsDraft.isEmpty || ignoredCommandsDraft == old.joined(separator: ", ") {
                ignoredCommandsDraft = new.joined(separator: ", ")
            }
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
                    .onSubmit { if let first = searchHits.first { open(first) } }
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

            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(SettingsSection.allCases) { section in sidebarRow(section) }
                }
                .padding(.horizontal, 10)
            } else {
                searchResults
            }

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

    private var searchResults: some View {
        let hits = searchHits
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if hits.isEmpty {
                    Text(zh ? "找不到匹配的设置" : "No matching settings")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(hits) { hit in
                    Button { open(hit) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hit.title).font(.system(size: 13, weight: .medium))
                            if hit.title != hit.section.title(lang: lang) {
                                Text(hit.section.title(lang: lang)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func sidebarRow(_ section: SettingsSection) -> some View {
        let isSelected = settingsStore.selectedSection == section
        return Button {
            searchTarget = nil
            settingsStore.selectedSection = section
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(isSelected ? 0.14 : 0.08))
                        .frame(width: 22, height: 22)
                    Image(systemName: section.iconName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.75))
                }

                Text(section.title(lang: lang))
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.82))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                if section == .agentsHooks && !integrationItems.isEmpty {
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
                Text(settingsStore.selectedSection.title(lang: lang))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)

                if let toastMessage {
                    Text(toastMessage)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(Color.white.opacity(0.14))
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

            warnings
            ScrollViewReader { proxy in
                ScrollView {
                    sectionContents
                        .padding(.horizontal, 22)
                        .padding(.vertical, 18)
                }
                .id(settingsStore.selectedSection)
                .task(id: searchTarget) {
                    guard let target = searchTarget else { return }
                    // Allow the selected section and all its row anchors to be laid out.
                    await Task.yield()
                    guard !Task.isCancelled, target.section == settingsStore.selectedSection else { return }
                    if target.section == .agentsHooks && integrationItems.isEmpty && settingsStore.integrations.isBusy {
                        return
                    }
                    proxy.scrollTo(target.title, anchor: .center)
                    searchTarget = nil
                }
                .onChange(of: integrationItems) { _, items in
                    guard !items.isEmpty, let hit = searchTarget, hit.section == .agentsHooks else { return }
                    proxy.scrollTo(hit.title, anchor: .center)
                    searchTarget = nil
                }
            }
        }
    }

    @ViewBuilder
    private var sectionContents: some View {
        switch settingsStore.selectedSection {
        case .attention:
            AttentionSettingsView(settings: settingsStore)
        case .sourcesSync:
            SourceSettingsView(settingsStore: settingsStore, store: store)
        case .agentsHooks:
            IntegrationSettingsView(settingsStore: settingsStore, store: store, cliBinaryPath: cliBinaryPath)
        case .filters:
            FilterSettingsView(settingsStore: settingsStore, ignoredCommandsDraft: $ignoredCommandsDraft,
                               cliBinaryPath: cliBinaryPath, showToast: showToast)
        case .shortcuts:
            ShortcutSettingsView(settingsStore: settingsStore, showToast: showToast)
        case .general:
            GeneralSettingsView(settingsStore: settingsStore, showToast: showToast)
        }
    }

    @ViewBuilder
    private var warnings: some View {
        if let issue = settingsStore.configurationIssue {
            VStack(alignment: .leading, spacing: 8) {
                Text(issue).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                HStack {
                    if settingsStore.canRetrySave {
                        Button(zh ? "重试保存" : "Retry save") { settingsStore.retrySave() }
                    }
                    Button(settingsStore.canRetrySave
                        ? (zh ? "放弃更改并重读" : "Discard edits and reload")
                        : (zh ? "重新读取" : "Reload")) {
                            settingsStore.reloadIfChanged(force: true)
                    }
                    if settingsStore.canRepairConfiguration {
                        Button(settingsStore.configurationMissing
                            ? (zh ? "重新创建设置" : "Recreate settings")
                            : (zh ? "备份并修复" : "Back up and repair")) {
                            settingsStore.repairConfiguration()
                        }
                    }
                }
                .buttonStyle(RaycastPillButtonStyle())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22).padding(.top, 10)
        }
        if let error = store.lastError {
            HStack {
                Text(error).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                Spacer()
                if let retry = settingsStore.retryConnection {
                    Button(zh ? "重试连接" : "Retry connection", action: retry)
                        .buttonStyle(RaycastPillButtonStyle())
                }
            }
            .padding(.horizontal, 22).padding(.top, 10)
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
