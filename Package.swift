// swift-tools-version:6.2

import PackageDescription

let package = Package(
    name: "SpiderMail",
    platforms: [.macOS(.v15)],  // swift-nio-imap 0.5.0 requires macOS 15
    products: [
        .library(name: "SpiderPrivacy", targets: ["SpiderPrivacy"]),
        .library(name: "SpiderStore", targets: ["SpiderStore"]),
        .library(name: "SpiderIMAP", targets: ["SpiderIMAP"]),
        .executable(name: "spider-spike", targets: ["SpiderSpike"]),
    ],
    dependencies: [
        .package(path: "Vendor/GRDB"),  // GRDB 7.12.1 built against SQLCipher 4.20.0
        .package(url: "https://github.com/apple/swift-nio-imap.git", exact: "0.5.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.64.0"),
    ],
    targets: [
        // Pure logic: tracker pixel removal, link tag cleaning. No dependencies, no I/O.
        .target(name: "SpiderPrivacy"),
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
    ]
)
