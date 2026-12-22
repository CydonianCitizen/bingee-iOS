#if !DEBUG
import Foundation
@testable import Bingee

/// Test-only notification center used when `Bingee` is built in Release without DEBUG fixtures.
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
