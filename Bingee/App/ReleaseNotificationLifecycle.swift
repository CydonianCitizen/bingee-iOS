import Observation
import UIKit
import UserNotifications

@MainActor
@Observable
final class ReleaseNotificationInbox {
    struct Tap: Equatable {
        let id: String
        let link: ReleaseNotificationLink?
    }

    private(set) var next: Tap?
    private var waiting: [Tap] = []
    private var recent: [String] = []

    func receive(id: String, link: ReleaseNotificationLink?) {
        guard id.hasPrefix(ReleaseNotificationRequest.prefix), !recent.contains(id) else { return }
        recent.append(id)
        if recent.count > 128 { recent.removeFirst() }
        let tap = Tap(id: id, link: link)
        if next == nil {
            next = tap
        } else {
            if waiting.count == 32 { waiting.removeFirst() }
            waiting.append(tap)
        }
    }

    func consume(_ tap: Tap) {
        guard next == tap else { return }
        next = waiting.isEmpty ? nil : waiting.removeFirst()
    }
}

final class ReleaseNotificationLifecycle: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let inbox = ReleaseNotificationInbox()

    func application(_ application: UIApplication,
                     willFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else {
            completionHandler()
            return
        }
        let request = response.notification.request
        let id = request.identifier
        let link = ReleaseNotificationLink(request.content.userInfo)
        Task { @MainActor in
            inbox.receive(id: id, link: link)
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        // The system applies the person's current banner, sound, Focus and Summary settings.
        completionHandler([.banner, .list, .sound])
    }
}
