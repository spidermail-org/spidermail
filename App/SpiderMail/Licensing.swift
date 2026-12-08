import Foundation
import SpiderSync

/// Where the licence key and the trial's start are kept, and the build's public key.
/// Checking is `License` in SpiderSync: a signature check on this Mac, never a connection.
enum Licensing {
    static let service = "com.nihaln.spidermail.license"
    private static let keyAccount = "key"
    private static let firstLaunchAccount = "first-launch"

    /// Build setting SPIDER_LICENSE_PUBLIC_KEY (64 hex digits) -> Info.plist. Empty = this build
    /// needs no licence (your own build from source, debug builds).
    static var publicKeyHex: String? {
        #if DEBUG
        // Local payment testing: keys made by the site running on this Mac are signed with its own
        // test key, not the server's. Debug builds only.
        if let dev = ProcessInfo.processInfo.environment["SPIDER_DEV_LICENSE_PUBLIC_KEY"], !dev.isEmpty { return dev }
        #endif
        let v = (Bundle.main.object(forInfoDictionaryKey: "SpiderLicensePublicKey") as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        return v.isEmpty || v.hasPrefix("$(") ? nil : v
    }

    @MainActor static var pricingURL: URL? { AppModel.siteHost.flatMap { URL(string: "https://\($0)/pricing") } }
    @MainActor static var recoverURL: URL? { AppModel.siteHost.flatMap { URL(string: "https://\($0)/license") } }

    static func currentState() async -> License.State {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["SPIDER_DEV_LICENSE"] {
        case "expired": return .expired
        case "trial": return .trial(daysLeft: 5)
        default: break
        }
        #endif
        guard let publicKeyHex else { return .notRequired }
        let key = (try? await Keychain.readAsync(service: service, account: keyAccount)).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) }
        return License.state(key: key, firstLaunch: await firstLaunch(), publicKeyHex: publicKeyHex)
    }

    /// Saves `key` when it is valid for this build. Returns whether it was.
    static func save(key: String) async -> Bool {
        guard let publicKeyHex, License.verify(key, publicKeyHex: publicKeyHex) != nil else { return false }
        let text = key.filter { !$0.isWhitespace }
        return (try? await Keychain.writeAsync(Data(text.utf8), service: service, account: keyAccount)) != nil
    }

    /// The first time this build with a licence check ran on this Mac, written once.
    private static func firstLaunch() async -> Date {
        if let data = try? await Keychain.readAsync(service: service, account: firstLaunchAccount),
           let seconds = Double(String(decoding: data, as: UTF8.self)) {
            return Date(timeIntervalSince1970: seconds)
        }
        let now = Date()
        try? await Keychain.writeAsync(Data(String(now.timeIntervalSince1970).utf8), service: service, account: firstLaunchAccount)
        return now
    }
}
