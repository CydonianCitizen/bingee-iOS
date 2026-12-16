import Foundation
import UserNotifications

enum ReleaseNotificationAuthorization: Equatable, Sendable {
    case undetermined, denied, authorized, provisional, unavailable

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .undetermined
        case .denied: self = .denied
        case .authorized, .ephemeral: self = .authorized
        case .provisional: self = .provisional
        @unknown default: self = .unavailable
        }
    }

    var permitsScheduling: Bool { self == .authorized || self == .provisional }
}

struct ReleaseNotificationPermission: Equatable, Sendable {
    var authorization: ReleaseNotificationAuthorization
    var sound: Bool = false
}

struct ReleaseNotificationLink: Equatable, Sendable {
    let reference: MediaReference

    var payload: [String: String] {
        ["v": "1", "source": "TMDB", "kind": reference.kind.portableName,
         "id": reference.identifier.canonical.string]
    }

    init(reference: MediaReference) { self.reference = reference }

    init?(_ payload: [AnyHashable: Any]) {
        guard payload.count == 4, payload["v"] as? String == "1",
              payload["source"] as? String == "TMDB",
              let type = payload["kind"] as? String, let kind = MediaKind(portableName: type),
              let id = payload["id"] as? String, id.utf8.count <= 19,
              let external = ExternalIdentifier(provider: .tmdb, literal: id),
              external.canonical.string == id else { return nil }
        reference = MediaReference(kind: kind, identifier: external)
    }
}

struct ReleaseNotificationRequest: Equatable, Sendable {
    static let prefix = "com.cydoniancitizen.bingee.release.v1."
    let id: String
    let date: Date
    let zone: String
    let title: String
    let body: String
    let payload: [String: String]
    let sound: Bool
}

struct PendingReleaseNotification: Sendable {
    let id: String
    let request: ReleaseNotificationRequest?
}

@MainActor
protocol ReleaseNotificationCenter {
    func permission() async -> ReleaseNotificationPermission
    func requestAuthorization(provisional: Bool) async throws
    func pending() async -> [PendingReleaseNotification]
    func delivered() async -> [String: Date]
    func add(_ request: ReleaseNotificationRequest) async throws
    func remove(_ ids: [String])
}

@MainActor
struct AppleReleaseNotificationCenter: ReleaseNotificationCenter {
    private let center = UNUserNotificationCenter.current()

    func permission() async -> ReleaseNotificationPermission {
        let settings = await center.notificationSettings()
        let authorization = ReleaseNotificationAuthorization(settings.authorizationStatus)
        return .init(authorization: authorization, sound: authorization == .authorized && settings.soundSetting == .enabled)
    }

    func requestAuthorization(provisional: Bool) async throws {
        let options: UNAuthorizationOptions = provisional ? [.alert, .sound, .provisional] : [.alert, .sound]
        _ = try await center.requestAuthorization(options: options)
    }

    func pending() async -> [PendingReleaseNotification] {
        await center.pendingNotificationRequests().compactMap { item in
            guard item.identifier.hasPrefix(ReleaseNotificationRequest.prefix) else { return nil }
            let request: ReleaseNotificationRequest?
            if let trigger = item.trigger as? UNCalendarNotificationTrigger, !trigger.repeats,
               let date = trigger.nextTriggerDate(), let zone = trigger.dateComponents.timeZone,
               let link = ReleaseNotificationLink(item.content.userInfo) {
                request = .init(id: item.identifier, date: date, zone: zone.identifier,
                                title: item.content.title, body: item.content.body,
                                payload: link.payload, sound: item.content.sound != nil)
            } else {
                request = nil
            }
            return .init(id: item.identifier, request: request)
        }
    }

    func delivered() async -> [String: Date] {
        await center.deliveredNotifications().reduce(into: [:]) { result, notification in
            let id = notification.request.identifier
            guard id.hasPrefix(ReleaseNotificationRequest.prefix) else { return }
            result[id] = max(result[id] ?? .distantPast, notification.date)
        }
    }

    func add(_ request: ReleaseNotificationRequest) async throws {
        guard let zone = TimeZone(identifier: request.zone) else { throw ReleaseNotificationError.invalidTrigger }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var components = calendar.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: request.date)
        components.calendar = calendar
        components.timeZone = zone
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        guard trigger.nextTriggerDate() == request.date else { throw ReleaseNotificationError.invalidTrigger }
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        content.userInfo = request.payload
        if request.sound { content.sound = .default }
        try await center.add(UNNotificationRequest(identifier: request.id, content: content, trigger: trigger))
    }

    func remove(_ ids: [String]) {
        let owned = ids.filter { $0.hasPrefix(ReleaseNotificationRequest.prefix) }
        if !owned.isEmpty { center.removePendingNotificationRequests(withIdentifiers: owned) }
    }
}

enum ReleaseNotificationError: Error {
    case invalidTrigger, schedulingIncomplete
}

enum ReleaseNotificationPolicy {
    static let hour = 9
    static let horizon: Int64 = 7
    static let candidateLimit = 200
    static let pendingLimit = 60
    static let catchUpDelay: TimeInterval = 30
    static let claimDuration: TimeInterval = 300
    static let retention: TimeInterval = 30 * 24 * 60 * 60

    static func plan(day: CivilDate, lead: Int64, today: CivilDate, now: Date, zone: TimeZone,
                     pending: ReleaseNotificationRequest?) -> (date: Date, catchUp: Bool, remaining: Int)? {
        guard let leadDay = day.adding(days: -lead), day >= today,
              day.epochDay - today.epochDay <= horizon else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone

        func morning(_ civil: CivilDate) -> Date? {
            guard (1...9999).contains(civil.year) else { return nil }
            let components = DateComponents(year: Int(civil.year), month: Int(civil.month), day: Int(civil.day),
                                            hour: hour, minute: 0, second: 0)
            guard let date = calendar.date(from: components),
                  calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date) == components
            else { return nil }
            return date
        }

        guard morning(day) != nil else { return nil }
        if let preferred = morning(leadDay), preferred > now {
            return (preferred, false, Int(lead))
        }
        guard today >= leadDay else {
            // The lead day can be skipped entirely when the zone moves its civil date forward.
            if let nextDay = leadDay.adding(days: 1), nextDay <= day, let next = morning(nextDay), next > now {
                return (next, false, Int(day.epochDay - nextDay.epochDay))
            }
            return nil
        }
        let date = pending.flatMap { $0.zone == zone.identifier && $0.date > now ? $0.date : nil }
            ?? Date(timeIntervalSince1970: ceil(now.timeIntervalSince1970 + catchUpDelay))
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let y = parts.year, let m = parts.month, let d = parts.day,
              let fireDay = CivilDate(year: Int32(y), month: Int32(m), day: Int32(d)),
              fireDay == today, fireDay <= day else { return nil }
        return (date, true, Int(day.epochDay - fireDay.epochDay))
    }
}

#if DEBUG
/// UI fixtures exercise app integration without changing the simulator's shared notification permissions.
@MainActor
final class FixtureReleaseNotificationCenter: ReleaseNotificationCenter {
    private var current: ReleaseNotificationPermission
    private var requests: [String: ReleaseNotificationRequest] = [:]

    init(_ authorization: ReleaseNotificationAuthorization = .undetermined) {
        current = .init(authorization: authorization, sound: authorization == .authorized)
    }

    func permission() async -> ReleaseNotificationPermission { current }

    func requestAuthorization(provisional: Bool) async throws {
        current = .init(authorization: provisional ? .provisional : .authorized, sound: !provisional)
    }

    func pending() async -> [PendingReleaseNotification] {
        requests.values.map { .init(id: $0.id, request: $0) }
    }

    func delivered() async -> [String: Date] { [:] }
    func add(_ request: ReleaseNotificationRequest) async throws { requests[request.id] = request }
    func remove(_ ids: [String]) { for id in ids { requests[id] = nil } }
}
#endif
