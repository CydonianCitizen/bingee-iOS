import Observation
import UIKit
import UserNotifications

@MainActor
@Observable
final class ReleaseNotificationInbox {
    struct Tap: Equatable {
        let id: String
        let link: ReleaseNotificationLink?
        var widgetURL: URL? = nil
        var destination: SystemDestination? = nil
    }

    private(set) var next: Tap?
    private var waiting: [Tap] = []
    private var recent: [String] = []

    func receive(id: String, link: ReleaseNotificationLink?) {
        guard id.hasPrefix(ReleaseNotificationRequest.prefix), !recent.contains(id) else { return }
        recent.append(id)
        if recent.count > 128 { recent.removeFirst() }
        let tap = Tap(id: id, link: link)
        enqueue(tap)
    }

    func receive(destination: SystemDestination) {
        guard (waiting.last ?? next)?.destination != destination else { return }
        enqueue(Tap(id: UUID().uuidString, link: nil, destination: destination))
    }

    func receive(widgetURL: URL) {
        guard widgetURL.scheme == WidgetRoute.scheme else { return }
        if let destination = SystemDestination(url: widgetURL) {
            receive(destination: destination)
            return
        }
        let url = WidgetRoute(widgetURL)?.url ?? WidgetRoute.home
        guard next?.widgetURL != url, !waiting.contains(where: { $0.widgetURL == url }) else { return }
        enqueue(Tap(id: UUID().uuidString, link: nil, widgetURL: url))
    }

    private func enqueue(_ tap: Tap) {
        if next == nil {
            next = tap
        } else {
            if waiting.count == 32 { waiting.removeFirst() }
            waiting.append(tap)
        }
    }

    func claimDestination(
        _ tap: Tap,
        isActive: () -> Bool,
        generation: () async throws -> Int64?
    ) async -> Int64? {
        let resolved: Int64?
        do {
            resolved = try await generation()
        } catch is CancellationError {
            return nil
        } catch {
            // A failed lookup must not block later requests in the active scene.
            resolved = nil
        }
        guard !Task.isCancelled, isActive(), next == tap else { return nil }
        consume(tap)
        return resolved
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
        SystemDestinationDispatcher.attach(inbox)
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = ShortcutSceneDelegate.self
        return configuration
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
