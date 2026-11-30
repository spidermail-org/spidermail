// swift-tools-version:6.2

import PackageDescription

let package = Package(
    name: "SpiderMail",
    platforms: [.macOS(.v15)],  // swift-nio-imap requires macOS 15
    products: [
        .library(name: "SpiderPrivacy", targets: ["SpiderPrivacy"]),
        .library(name: "SpiderStore", targets: ["SpiderStore"]),
        .library(name: "SpiderIMAP", targets: ["SpiderIMAP"]),
        .executable(name: "spider-spike", targets: ["SpiderSpike"]),
    ],
    dependencies: [
        .package(path: "Vendor/GRDB"),  // GRDB 7.12.1 built against SQLCipher 4.20.0
        // Pinned to the commit SwiftMail pins (SPM cannot mix a version and a revision of one package).
        .package(url: "https://github.com/apple/swift-nio-imap", revision: "14ad3887dab9ca5aba38ee0ace18fddf40e9491f"),
        // SwiftMail 1.18.0 (BSD-2-Clause): MIME parsing (and IMAP/SMTP, under evaluation).
        .package(url: "https://github.com/Cocoanetics/SwiftMail.git", revision: "3b09f6e7de8273c19fb5c8f296cd2bdecc55c99e"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.64.0"),
        // SwiftSoup (MIT): HTML parsing for the privacy pipeline.
        .package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.14.5"),
    ],
    targets: [
        // Privacy pipeline: HTML sanitising, tracker removal, remote-content gating, link cleaning. No I/O.
        .target(
            name: "SpiderPrivacy",
            dependencies: [.product(name: "SwiftSoup", package: "SwiftSoup")]
        ),
        // Encrypted local mail store (SQLCipher) with FTS5 search.
        .target(
            name: "SpiderStore",
            dependencies: [.product(name: "GRDB", package: "GRDB")]
        ),
        // IMAP access on top of swift-nio-imap's async IMAPCommands layer.
        .target(
            name: "SpiderIMAP",
            dependencies: [
                .product(name: "IMAPCommands", package: "swift-nio-imap"),
                .product(name: "NIOIMAP", package: "swift-nio-imap"),
                .product(name: "NIOCore", package: "swift-nio"),
            ],
            swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]
        ),
        // M0 spike: IMAP -> encrypted store -> search, end to end, from the command line.
        .executableTarget(
            name: "SpiderSpike",
            dependencies: ["SpiderIMAP", "SpiderStore", "SpiderPrivacy"],
            swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]
        ),
        .testTarget(name: "SpiderPrivacyTests", dependencies: ["SpiderPrivacy"]),
        .testTarget(name: "SpiderStoreTests", dependencies: ["SpiderStore"]),
        .testTarget(name: "SpiderIMAPTests", dependencies: ["SpiderIMAP"]),
        .testTarget(
            name: "SpiderIntegrationTests",
            dependencies: [.product(name: "SwiftMail", package: "SwiftMail")]
        ),
        .testTarget(
            name: "SpiderMIMEEvalTests",
            dependencies: [.product(name: "SwiftMail", package: "SwiftMail")]
        ),
    ]
)
