import AppKit
import NotchFlowCore
import UserNotifications

struct AlertDeliveryPlan {
    let sound: Bool
    let notify: [AttentionEvent]

    init(_ events: [AttentionEvent], preferences: AttentionPreferences) {
        let allowed = events.filter { preferences.allows($0) && !$0.seen }
        sound = preferences.sound && !allowed.isEmpty
        notify = preferences.notifications ? allowed.filter {
            $0.isResult || $0.concern != nil || $0.escalated || !preferences.remindOnce
        } : []
    }
}

/// System notifications never contain a prompt, directory, command or persistent session ID.
@MainActor
final class AlertDelivery: NSObject, UNUserNotificationCenterDelegate {
    private var targets: [String: UInt64] = [:]
    private var visit: ((UInt64) -> Void)?
    private var lastSound = Date.distantPast

    func start(visit: @escaping (UInt64) -> Void) {
        self.visit = visit
        guard Bundle.main.bundleIdentifier == "com.notchflow.app" else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.removeAllDeliveredNotifications()
    }

    func stop() {
        visit = nil
        targets.removeAll()
        guard Bundle.main.bundleIdentifier == "com.notchflow.app" else { return }
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    func update(_ new: [AttentionEvent], valid: Set<UInt64>,
                preferences: AttentionPreferences, language: AppLanguage) {
        let plan = AlertDeliveryPlan(new, preferences: preferences)
        if plan.sound && Date().timeIntervalSince(lastSound) >= 3 {
            lastSound = Date()
            NSSound(named: "Tink")?.play()
        }
        guard !targets.isEmpty || !plan.notify.isEmpty,
              Bundle.main.bundleIdentifier == "com.notchflow.app" else { return }
        let center = UNUserNotificationCenter.current()
        let obsolete = targets.filter { !preferences.notifications || !valid.contains($0.value) }.map(\.key)
        if !obsolete.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: obsolete)
            center.removeDeliveredNotifications(withIdentifiers: obsolete)
            for id in obsolete { targets[id] = nil }
        }
        for event in plan.notify where !targets.values.contains(event.id) {
            let key = UUID().uuidString
            targets[key] = event.id
            let content = UNMutableNotificationContent()
            content.title = event.label(language)
            content.body = language == .zhHans ? "点击返回任务" : "Click to return to the task"
            content.threadIdentifier = "notchflow"
            center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil)) { [weak self] error in
                let failed = error != nil
                Task { @MainActor in
                    if failed { self?.targets[key] = nil }
                    if self?.targets[key] == nil {
                        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [key])
                    }
                }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                           willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                           didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let key = response.notification.request.identifier
        await MainActor.run {
            guard let event = targets.removeValue(forKey: key) else { return }
            visit?(event)
        }
    }
}
