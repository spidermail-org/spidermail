// swift-tools-version:5.9
// Vendored SwiftMail 1.18.0, commit 3b09f6e7de8273c19fb5c8f296cd2bdecc55c99e
// (https://github.com/Cocoanetics/SwiftMail), BSD-2-Clause (see LICENSE).
// Modified for spider-mail: tests, demos and docs removed (and with them the swift-dotenv,
// swift-argument-parser and swift-testing dependencies), and one addition:
//   Sources/SwiftMail/IMAP/IMAPServer+GmailSearch.swift  (UID SEARCH X-GM-RAW, Gmail's own search)
// To update: copy Sources and LICENSE from the new tag's commit, keep that file, and take the
// dependency list (the swift-nio-imap revision above all) from upstream's Package.swift.

import PackageDescription

let package = Package(
    name: "SwiftMail",
    platforms: [.macOS("15.0"), .iOS("18.0")],
    products: [
        .library(name: "SwiftMail", targets: ["SwiftMail"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-log.git", from: "1.11.0"),
        .package(url: "https://github.com/Cocoanetics/SwiftCross", from: "1.2.0"),
        .package(url: "https://github.com/apple/swift-nio", from: "2.101.3"),
        // Upstream pins this by revision (main past 0.4.0, for apple/swift-nio-imap#849).
        .package(url: "https://github.com/apple/swift-nio-imap", revision: "14ad3887dab9ca5aba38ee0ace18fddf40e9491f"),
        .package(url: "https://github.com/apple/swift-nio-ssl", from: "2.37.1"),
        .package(url: "https://github.com/apple/swift-collections.git", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "SwiftMail",
            dependencies: [
                .product(name: "NIO", package: "swift-nio"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "NIOIMAP", package: "swift-nio-imap"),
                .product(name: "OrderedCollections", package: "swift-collections"),
                .product(name: "SwiftCross", package: "SwiftCross"),
            ]
        ),
    ]
)
