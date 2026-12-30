import Foundation
import Testing
@testable import Bingee

@Suite(.timeLimit(.minutes(1)))
struct AppUpdateCheckerTests {
    private func checker(_ body: String = "{}", status: Int = 200, installed: String = "0.8.0") -> AppUpdateChecker {
        AppUpdateChecker(installed: installed) { request in
            #expect(request.url == AppUpdateChecker.endpoint)
            #expect(request.timeoutInterval == 10)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func release(_ tag: String, draft: Bool = false, prerelease: Bool = false) -> String {
        #"{"tag_name":"\#(tag)","draft":\#(draft),"prerelease":\#(prerelease),"html_url":"https://example.com/other"}"#
    }

    @Test func onlyExactStableVersionsAreRead() throws {
        #expect(AppVersion("0.8.0")?.description == "0.8.0")
        #expect(AppVersion("v12.0.3")?.description == "12.0.3")
        for text in ["", "1", "1.2", "1.2.3.4", "1.2.3-beta", "1.2.3+4", "release-1.2.3", "V1.2.3", "01.2.3", "1.2.x",
                     " 1.2.3", "1.2.3\n", "-1.2.3", "1.2.99999999999999999999", "١.٢.٣"] {
            #expect(AppVersion(text) == nil, "\(text)")
        }
    }

    @Test func versionsCompareAsNumbers() throws {
        let ordered = try ["0.8.0", "0.8.1", "0.8.10", "0.10.0", "1.0.0", "1.0.1", "10.0.0"].map { try #require(AppVersion($0)) }
        #expect(ordered.reversed().sorted() == ordered)
    }

    @Test func onlyANewerReleaseIsOffered() async throws {
        #expect(try await checker(release("v0.8.1")).check() == .available(#require(AppVersion("0.8.1"))))
        #expect(try await checker(release("0.10.0")).check() == .available(#require(AppVersion("0.10.0"))))
        #expect(try await checker(release("v0.8.0")).check() == .current)
        #expect(try await checker(release("v0.7.9")).check() == .current)
        #expect(try await checker(status: 404).check() == .nothingPublished)
    }

    @Test(arguments: [(403, BingeeError.rateLimited), (429, .rateLimited), (301, .invalidRemoteResponse), (500, .invalidRemoteResponse)])
    func refusedRequestsAreReported(status: Int, error: BingeeError) async {
        await #expect(throws: error) { try await checker(release("v9.0.0"), status: status).check() }
    }

    @Test func unusableReleasesAreNotOffered() async {
        for body in ["", "[]", "{}", release("v9.0.0-beta"), release("latest"), release("v9.0.0", draft: true),
                     release("v9.0.0", prerelease: true)] {
            await #expect(throws: BingeeError.invalidRemoteResponse, "\(body)") { try await checker(body).check() }
        }
    }

    @Test func offlineAndCancellationStayDistinct() async {
        let offline = AppUpdateChecker(installed: "0.8.0") { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: BingeeError.networkUnavailable) { try await offline.check() }
        let cancelled = AppUpdateChecker(installed: "0.8.0") { _ in throw URLError(.cancelled) }
        await #expect(throws: CancellationError.self) { try await cancelled.check() }
    }

    @Test func addressesAndInstalledVersionAreTheExpectedOnes() {
        #expect(AppUpdateChecker.endpoint.absoluteString == "https://api.github.com/repos/CydonianCitizen/bingee-iOS/releases/latest")
        #expect(AppUpdateChecker.releasePage.absoluteString == "https://github.com/CydonianCitizen/bingee-iOS/releases/latest")
        #expect(AppVersion(AppUpdateChecker().installed) != nil)
    }

    @Test func theReleaseOfThisBuildIsNotOffered() async throws {
        let installed = AppUpdateChecker().installed
        let version = try #require(AppVersion(installed))
        #expect(try await checker(release("v\(installed)"), installed: installed).check() == .current)
        let next = try #require(AppVersion("\(version.major).\(version.minor).\(version.patch + 1)"))
        #expect(try await checker(release("v\(next)"), installed: installed).check() == .available(next))
    }
}
