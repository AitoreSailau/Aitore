import Cocoa
import UserNotifications

// MARK: - Notifications about updates
//
// The app replaces itself silently, so afterwards an ordinary macOS notification says what happened.
// macOS asks for permission the first time there is something to say, not at the first launch.

final class UpdateNotices: NSObject, UNUserNotificationCenterDelegate {
    static let shared = UpdateNotices()

    /// What a version brought, in a few words. Without an entry the notification only names the version
    private static func news(_ version: String) -> String? {
        switch version {
        case "2.2": return tr("Знакомство с приложением, шрифты для текста песен, музыка мышью с экрана блокировки и новый фон настроек.")
        default: return nil
        }
    }

    var enabled: Bool = UserDefaults.standard.object(forKey: "updateNotices") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "updateNotices") }
    }

    /// Outside of an .app there is no notification centre, and asking for it would crash
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundlePath.hasSuffix(".app") && Bundle.main.bundleIdentifier != nil ? .current() : nil
    }

    /// Before the launch ends, or a click that started the app is lost
    func start() { center?.delegate = self }

    func installed(_ version: String) {
        send(id: "installed", title: tr("Aitore обновилась до %@", version),
             body: Self.news(version) ?? tr("Нажмите, чтобы посмотреть, что нового."), version: version)
    }

    /// Once for every version: the updater tries again every few hours
    func failed(_ version: String, _ why: String) {
        let key = "updateFailureNoticed"
        guard UserDefaults.standard.string(forKey: key) != version else { return }
        UserDefaults.standard.set(version, forKey: key)
        send(id: "failed", title: tr("Aitore не смогла обновиться до %@", version),
             body: tr("Причина: %@. Нажмите, чтобы скачать вручную.", why), version: version)
    }

    private func send(id: String, title: String, body: String, version: String) {
        guard enabled, let center = center else { return }
        center.requestAuthorization(options: [.alert]) { ok, _ in
            guard ok else { return }
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body
            c.userInfo = ["version": version]
            center.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
        }
    }

    // MARK: Delegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list])
    }

    /// A click opens the page of that release
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let v = response.notification.request.content.userInfo["version"] as? String,
           v.range(of: "^[0-9.]+$", options: .regularExpression) != nil,
           let url = URL(string: "https://github.com/AitoreSailau/Aitore/releases/tag/v\(v)") {
            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        }
        done()
    }
}
