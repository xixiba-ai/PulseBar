import AppKit
import UserNotifications

final class AnomalyNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AnomalyNotifications()
    static let cooldown: TimeInterval = 15 * 60
    private static let defaultsKey = "PulseBar.lastAnomalyNotifications"
    private var onOpen: ((UUID) -> Void)?

    func activate(onOpen: @escaping (UUID) -> Void) {
        self.onOpen = onOpen
        UNUserNotificationCenter.current().delegate = self
    }

    func status(_ completion: @escaping (UNAuthorizationStatus) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async { completion(settings.authorizationStatus) }
        }
    }

    func requestAuthorization(_ completion: @escaping (UNAuthorizationStatus) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            self.status(completion)
        }
    }

    static func canNotify(last: TimeInterval?, now: TimeInterval) -> Bool {
        guard let last, now >= last else { return true }
        return now - last >= cooldown
    }

    func post(_ event: AnomalyEvent) {
        status { status in
            guard status == .authorized || status == .provisional else { return }
            let defaults = UserDefaults.standard
            let now = Date().timeIntervalSince1970
            var timestamps = defaults.dictionary(forKey: Self.defaultsKey) as? [String: Double] ?? [:]
            let kind = event.kind.rawValue
            guard Self.canNotify(last: timestamps[kind], now: now) else { return }
            timestamps[kind] = now
            defaults.set(timestamps, forKey: Self.defaultsKey)

            let content = UNMutableNotificationContent()
            content.title = event.kind.title
            content.body = L("观测值 \(event.kind.formatValue(event.peak))，持续 \(Int(event.duration)) 秒。点击查看异常事件。")
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: event.id.uuidString, content: content, trigger: nil)) { error in
                guard error != nil else { return }
                DispatchQueue.main.async {
                    var saved = defaults.dictionary(forKey: Self.defaultsKey) as? [String: Double] ?? [:]
                    if saved[kind] == now {
                        saved.removeValue(forKey: kind)
                        defaults.set(saved, forKey: Self.defaultsKey)
                    }
                }
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let id = UUID(uuidString: response.notification.request.identifier) else {
            completionHandler()
            return
        }
        DispatchQueue.main.async {
            self.onOpen?(id)
            completionHandler()
        }
    }
}
