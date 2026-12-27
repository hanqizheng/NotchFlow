import Foundation
import NotchFlowCore
import Observation

/// Serializes reads, hook mutations and shell migrations off the UI thread.
actor IntegrationWorker {
    static let shared = IntegrationWorker()

    enum Request: Sendable, Equatable {
        case inspect
        case automatic
        case connectDetected
        case connect(IntegrationTarget, Bool)
        case syncCLI
        case syncFilters
    }

    struct Result: Sendable {
        var items: [IntegrationStatusItem]
        var changed: [IntegrationTarget]
        var error: String?

        func summary(for action: Request, language: AppLanguage) -> String {
            let zh = language == .zhHans
            let names = changed.map { $0.rawValue }.joined(separator: ", ")
            if let error {
                if names.isEmpty { return error }
                return zh ? "已更新 \(names)，其他接入出错。\(error)" : "Updated \(names). Other changes failed. \(error)"
            }
            switch action {
            case .inspect:
                let count = items.filter(\.detected).count
                return zh ? "检测到 \(count) 项环境" : "Detected \(count) environments"
            case .connect(let target, let enabled):
                let title = L10n.targetTitle(target, lang: language)
                guard items.contains(where: { $0.target == target && $0.installed == enabled }) else {
                    return title + (zh ? " · 状态未更新，请重新扫描。" : " · Status did not update. Please rescan.")
                }
                if enabled && target == .deepseek { return zh ? "插件已生成，请在 dsh 中启用。" : "Bundle ready. Enable it in dsh." }
                return title + " · " + (enabled ? L10n.installedBadge(language) : L10n.notInstalledBadge(language))
            case .syncCLI: return zh ? "已同步 CLI 链接" : "CLI link updated"
            case .syncFilters: return zh ? "已保存过滤规则" : "Filter rules saved"
            case .automatic, .connectDetected:
                if !names.isEmpty { return zh ? "已接入 \(names)" : "Connected \(names)" }
                return zh ? "没有新增接入" : "No new integrations"
            }
        }
    }

    func installedSources() -> (hosts: Set<HostAppKind>, terminals: Set<TerminalAppKind>) {
        (Set(HostAppKind.allCases.filter(\.isInstalledOnSystem)),
         Set(TerminalAppKind.allCases.filter(\.isInstalledOnSystem)))
    }

    func refreshShell() -> String? {
        do {
            try IntegrationManager.refreshZshThresholds()
            return nil
        } catch { return error.localizedDescription }
    }

    func perform(_ request: Request, path: String) -> Result {
        let before = IntegrationManager.statusAll()
        if request == .inspect { return Result(items: before, changed: []) }
        var failure: String?
        do {
            switch request {
            case .inspect: break
            case .automatic:
                let connected = try IntegrationManager.autoConnectDetectedNativeHooks(cliBinaryPath: path)
                if connected.isEmpty { return Result(items: before, changed: []) }
            case .connectDetected: _ = try IntegrationManager.installDetectedAll(cliBinaryPath: path)
            case .connect(let target, let enabled):
                if enabled { _ = try IntegrationManager.install(target: target, cliBinaryPath: path) }
                else { _ = try IntegrationManager.uninstall(target: target) }
            case .syncCLI:
                try IntegrationManager.ensureCLISymlink(targetBinaryPath: path)
                return Result(items: before, changed: [])
            case .syncFilters:
                // Preserve a disconnected Shell Hook and unrelated shell configuration.
                if before.contains(where: { $0.target == .iterm2Zsh && $0.installed }) {
                    try IntegrationManager.refreshZshThresholds()
                }
                return Result(items: before, changed: [])
            }
        } catch { failure = error.localizedDescription }
        // A thrown error can occur after other hosts were connected successfully.
        let after = IntegrationManager.statusAll()
        let changed = after.filter { item in
            before.contains { $0.target == item.target && $0.installed != item.installed }
        }.map(\.target)
        return Result(items: after, changed: changed, error: failure)
    }
}

@MainActor
@Observable
final class SettingsIntegrations {
    private(set) var items: [IntegrationStatusItem] = []
    private(set) var isBusy = false
    private(set) var message: String?
    private(set) var failed = false
    private(set) var lastRequest: IntegrationWorker.Request?

    func run(_ request: IntegrationWorker.Request, path: String, language: AppLanguage) {
        guard !isBusy else { return }
        isBusy = true
        Task { [weak self] in
            let result = await IntegrationWorker.shared.perform(request, path: path)
            guard let self else { return }
            items = result.items
            isBusy = false
            // A passive refresh on activation must not erase a mutation error.
            if request != .inspect || !failed {
                lastRequest = request
                if case .connect(let target, let enabled) = request {
                    failed = result.error != nil || !items.contains { $0.target == target && $0.installed == enabled }
                } else {
                    failed = result.error != nil
                }
                message = result.summary(for: request, language: language)
            }
        }
    }
}
