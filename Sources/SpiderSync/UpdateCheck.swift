import Foundation

/// A published build, as the site's `releases.json` lists it (written by `dev/release.sh` only
/// after Apple notarized the disk image).
public struct AppRelease: Sendable, Equatable {
    public var version: String
    public var build: String
    public var file: String
    public var sha256: String
    public var date: String
    public var minimumSystem: String
}

public enum UpdateResult: Sendable, Equatable {
    /// Nothing newer is published (or nothing is published at all).
    case upToDate
    case available(AppRelease)
}

/// Asks the app's own site whether a newer build exists. It runs only when the user chooses
/// "Check for Updates": never at launch, never on a timer. The request is a plain GET of a
/// static file with no query, no cookie and no identifier, so the site learns an IP address
/// and a time, as for any page view, and nothing about the mail or the Mac. Nothing is
/// downloaded or installed here: the result only says a newer version exists.
public struct UpdateChecker: Sendable {
    public struct Failed: Error, Equatable, CustomStringConvertible { public let description: String }

    let host: String
    let ledger: NetworkLedger?
    let configuration: URLSessionConfiguration

    /// `host` is the site's host name ("spidermail.example"), nothing else.
    public init(host: String, ledger: NetworkLedger?, configuration: URLSessionConfiguration = .ephemeral) {
        self.host = host
        self.ledger = ledger
        let config = configuration
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        self.configuration = config
    }

    public var listURL: URL? { Self.url(host: host, path: "/releases.json") }
    /// The page a person downloads the new version from (opened in the browser, never fetched here).
    public var downloadPage: URL? { Self.url(host: host, path: "/download") }

    static func url(host: String, path: String) -> URL? {
        let h = host.trimmingCharacters(in: .whitespaces).lowercased()
        // A bare host name only: letters, digits, dots and hyphens. No scheme, port, path or user.
        guard !h.isEmpty, h.contains("."), h.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" }),
              h.unicodeScalars.allSatisfy(\.isASCII) else { return nil }
        return URL(string: "https://\(h)\(path)")
    }

    public func check(currentVersion: String) async throws -> UpdateResult {
        guard let url = listURL else { throw Failed(description: "This build has no update address.") }
        ledger?.record(.update, host: url.host ?? host, port: 443, encrypted: true, accountID: nil,
                       detail: "Check for updates (you asked): the list of published versions")
        var request = URLRequest(url: url)
        request.setValue("Spider Mail", forHTTPHeaderField: "User-Agent")  // no version, no system details
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")       // not the system's language list
        let session = URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw Failed(description: "The site answered with status \((response as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        guard data.count <= 1_000_000 else { throw Failed(description: "The site's answer is not a release list.") }
        return try Self.result(from: data, currentVersion: currentVersion)
    }

    /// The newest valid entry, if it is newer than this build.
    static func result(from data: Data, currentVersion: String) throws -> UpdateResult {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = json["releases"] as? [[String: Any]] else {
            throw Failed(description: "The site's answer is not a release list.")
        }
        let releases = list.compactMap(release(from:))
        guard let newest = releases.max(by: { compare($0.version, $1.version) == .orderedAscending }),
              compare(newest.version, currentVersion) == .orderedDescending else { return .upToDate }
        return .available(newest)
    }

    // NSRegularExpression is thread-safe; these are never changed.
    static let filePattern = try! NSRegularExpression(pattern: #"^SpiderMail-\d+(\.\d+){1,3}\.dmg$"#)
    static let shaPattern = try! NSRegularExpression(pattern: #"^[0-9a-f]{64}$"#)
    static let versionPattern = try! NSRegularExpression(pattern: #"^\d+(\.\d+){0,3}$"#)

    /// The same checks the site makes: the text ends up on screen, so it is not trusted for its origin.
    static func release(from entry: [String: Any]) -> AppRelease? {
        func matches(_ regex: NSRegularExpression, _ s: String) -> Bool {
            regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
        }
        guard let version = entry["version"] as? String, matches(versionPattern, version),
              let file = entry["file"] as? String, matches(filePattern, file),
              let sha = entry["sha256"] as? String, matches(shaPattern, sha)
        else { return nil }
        return AppRelease(version: version, build: entry["build"] as? String ?? "", file: file, sha256: sha,
                          date: String((entry["date"] as? String ?? "").prefix(10)),
                          minimumSystem: String((entry["minimumSystem"] as? String ?? "").prefix(12)))
    }

    /// Numeric comparison part by part: 0.10 is newer than 0.9, and 1.0 equals 1.0.0.
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
}

/// The list is one static file on one host. A redirect would take the request somewhere the
/// ledger did not record.
final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
