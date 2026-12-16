import Foundation
import ServiceManagement

public enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case unavailable

    public var isOn: Bool {
        self == .enabled || self == .requiresApproval
    }
}

@MainActor
public enum LaunchAtLoginManager {
    public static func currentStatus() -> LaunchAtLoginStatus {
        guard isRunningFromAppBundle else {
            return .unavailable
        }
        return mapStatus(SMAppService.mainApp.status)
    }

    @discardableResult
    public static func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginStatus {
        guard isRunningFromAppBundle else {
            throw LaunchAtLoginError.requiresAppBundle
        }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        return mapStatus(SMAppService.mainApp.status)
    }

    public static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private static var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    private static func mapStatus(_ status: SMAppService.Status) -> LaunchAtLoginStatus {
        switch status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            // `.notFound` is returned by macOS before the app has ever been registered with ServiceManagement.
            return .disabled
        @unknown default:
            return .disabled
        }
    }
}

public enum LaunchAtLoginError: LocalizedError {
    case requiresAppBundle

    public var errorDescription: String? {
        switch self {
        case .requiresAppBundle:
            return "Launch at Login requires running NotchFlow.app from an application bundle."
        }
    }
}
