import Foundation

/// A stable release number: `MAJOR.MINOR.PATCH` with an optional leading "v".
/// Suffixes, missing parts and oversized numbers are refused rather than guessed (R-14).
struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    let major, minor, patch: Int

    init?(_ text: String) {
        // Nine digits always fit in Int.
        guard let match = text.wholeMatch(of: /v?(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})/),
              let major = Int(match.1), let minor = Int(match.2), let patch = Int(match.3) else { return nil }
        (self.major, self.minor, self.patch) = (major, minor, patch)
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

/// Reads the latest stable release that bingee publishes on GitHub (D-12). It runs only on request,
/// sends no personal data and never downloads or installs anything.
struct AppUpdateChecker: Sendable {
    enum Outcome: Equatable, Sendable {
        case current
        case available(AppVersion)
        case nothingPublished
    }

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let endpoint = URL(string: "https://api.github.com/repos/CydonianCitizen/bingee-iOS/releases/latest")!
    /// Fixed, so that a reply can never choose which page opens.
    static let releasePage = URL(string: "https://github.com/CydonianCitizen/bingee-iOS/releases/latest")!

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config)
    }()

    var installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    var transport: Transport = { try await Self.session.data(for: $0, delegate: BlockRedirects()) }

    /// Throws `BingeeError` or `CancellationError`.
    func check() async throws -> Outcome {
        guard let installed = AppVersion(installed) else { throw BingeeError.unknown }
        var request = URLRequest(url: Self.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("bingee-iOS", forHTTPHeaderField: "User-Agent")

        let data: Data, response: URLResponse
        do {
            (data, response) = try await transport(request)
            try Task.checkCancellation()
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw BingeeError.networkUnavailable
        }

        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 404: return .nothingPublished
        case 403, 429: throw BingeeError.rateLimited
        default: throw BingeeError.invalidRemoteResponse
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              !release.draft, !release.prerelease, let latest = AppVersion(release.tag_name) else {
            throw BingeeError.invalidRemoteResponse
        }
        return latest > installed ? .available(latest) : .current
    }

    private struct Release: Decodable {
        let tag_name: String
        let draft, prerelease: Bool
    }
}

#if DEBUG
extension AppUpdateChecker {
    /// UI tests never reach GitHub. Without a tag, the answer is the one for a project with no releases.
    static func fixture(arguments: [String]) -> Self {
        let tag = arguments.firstIndex(of: "-bingee-update-fixture").flatMap { index in
            arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        }
        return Self { request in
            let body = tag.map { #"{"tag_name":"\#($0)","draft":false,"prerelease":false}"# } ?? "{}"
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: tag == nil ? 404 : 200,
                                                     httpVersion: nil, headerFields: nil)!)
        }
    }
}
#endif
