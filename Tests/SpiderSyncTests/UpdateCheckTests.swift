import Foundation
import Testing
@testable import SpiderNet
@testable import SpiderSync

@Suite struct UpdateCheckTests {
    static let sha = String(repeating: "ab", count: 32)

    func list(_ versions: [String]) -> Data {
        let entries = versions.map { #"{"version":"\#($0)","build":"7","file":"SpiderMail-\#($0).dmg","size":10,"sha256":"\#(Self.sha)","date":"2026-12-01","minimumSystem":"15.0"}"# }
        return Data("{\"releases\":[\(entries.joined(separator: ","))]}".utf8)
    }

    @Test func newerVersionIsOffered() throws {
        let result = try UpdateChecker.result(from: list(["0.9.0", "0.10.0", "0.2.0"]), currentVersion: "0.9.0")
        guard case .available(let release) = result else { Issue.record("expected an update"); return }
        #expect(release.version == "0.10.0" && release.file == "SpiderMail-0.10.0.dmg")   // 0.10 is newer than 0.9
    }

    @Test func sameOrOlderOrEmptyMeansUpToDate() throws {
        #expect(try UpdateChecker.result(from: list(["0.1.0"]), currentVersion: "0.1.0") == .upToDate)
        #expect(try UpdateChecker.result(from: list(["0.1"]), currentVersion: "0.1.0") == .upToDate)       // 0.1 equals 0.1.0
        #expect(try UpdateChecker.result(from: list(["0.1.0"]), currentVersion: "0.2.0") == .upToDate)
        #expect(try UpdateChecker.result(from: list([]), currentVersion: "0.1.0") == .upToDate)
    }

    @Test func entriesThatAreNotOursAreIgnored() throws {
        let bad = Data(#"{"releases":[{"version":"9.0.0","file":"../evil.pkg","sha256":"\#(Self.sha)"},{"version":"9.0.0 <b>","file":"SpiderMail-9.0.0.dmg","sha256":"\#(Self.sha)"},{"version":"9.0.0","file":"SpiderMail-9.0.0.dmg","sha256":"short"}]}"#.utf8)
        #expect(try UpdateChecker.result(from: bad, currentVersion: "0.1.0") == .upToDate)
        #expect(throws: UpdateChecker.Failed.self) { try UpdateChecker.result(from: Data("<html>".utf8), currentVersion: "0.1.0") }
    }

    @Test func onlyAPlainHostBecomesAnAddress() {
        #expect(UpdateChecker(host: "spidermail.example", ledger: nil).listURL?.absoluteString == "https://spidermail.example/releases.json")
        #expect(UpdateChecker(host: "spidermail.example", ledger: nil).downloadPage?.absoluteString == "https://spidermail.example/download")
        for host in ["", "localhost", "evil.example/path", "user@evil.example", "evil.example:8080", "http://evil.example", "ex ample.com"] {
            #expect(UpdateChecker(host: host, ledger: nil).listURL == nil, "\(host)")
        }
    }
}
