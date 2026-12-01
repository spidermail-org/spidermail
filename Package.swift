// swift-tools-version:6.2

import PackageDescription

let package = Package(
    name: "SpiderMail",
    platforms: [.macOS(.v15)],  // SwiftMail / swift-nio-imap require macOS 15
    products: [
        .library(name: "SpiderPrivacy", targets: ["SpiderPrivacy"]),
        .library(name: "SpiderStore", targets: ["SpiderStore"]),
        .library(name: "SpiderSync", targets: ["SpiderSync"]),
        .library(name: "SpiderNet", targets: ["SpiderNet"]),
        .library(name: "SpiderAI", targets: ["SpiderAI"]),
        .library(name: "SpiderTUI", targets: ["SpiderTUI"]),
        .library(name: "SpiderMCP", targets: ["SpiderMCP"]),
        .executable(name: "spider-spike", targets: ["SpiderSpike"]),
    ],
    dependencies: [
        .package(path: "Vendor/GRDB"),  // GRDB 7.12.1 built against SQLCipher 4.20.0
        // SwiftMail 1.18.0 (BSD-2-Clause): IMAP, SMTP and MIME. Pinned by commit because it pins
        // swift-nio-imap by revision; see CLAUDE.md before bumping.
        .package(url: "https://github.com/Cocoanetics/SwiftMail.git", revision: "3b09f6e7de8273c19fb5c8f296cd2bdecc55c99e"),
        // swift-log (Apache-2.0): already used by SwiftMail; we only configure its output.
        .package(url: "https://github.com/apple/swift-log.git", from: "1.11.0"),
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
        // Sync engine, outbox and message logic over our own IMAPSession / SMTPTransport protocols.
        // It opens no connection: SwiftMail is used here only to parse MIME that is already stored.
        .target(
            name: "SpiderSync",
            dependencies: [
                "SpiderStore", "SpiderPrivacy",
                .product(name: "SwiftMail", package: "SwiftMail"),
                .product(name: "Logging", package: "swift-log"),
            ]
        ),
        // Everything that opens a connection, and nothing else: the IMAP and SMTP adapters, sign-in
        // (OAuth), one-click unsubscribe, the update check and the one HTTP client, each of which
        // writes to the network ledger before it connects. NetworkBoundaryTests keeps networking
        // APIs out of every other module.
        .target(
            name: "SpiderNet",
            dependencies: ["SpiderSync", "SpiderStore", .product(name: "SwiftMail", package: "SwiftMail")]
        ),
        // AI features (summaries, reply suggestions, rewrite, translate) over interchangeable
        // providers: on-device (Apple), a local model server, or a cloud API with the user's key.
        // Off by default; cloud calls are recorded in the network ledger.
        .target(name: "SpiderAI", dependencies: ["SpiderNet", "SpiderSync", "SpiderStore"]),
        // Terminal UI building blocks (text width, frames, keys, raw mode). No mail logic; the app
        // draws its terminal client with these (`Spider Mail --tui`).
        .target(name: "SpiderTUI"),
        // MCP server for AI agents (`Spider Mail --mcp`): protocol layer plus the mail tools.
        // Reads the store and queues changes in the outbox; it never opens a network connection.
        .target(name: "SpiderMCP", dependencies: ["SpiderStore", "SpiderSync", "SpiderPrivacy"]),
        // CLI: sync a real or test account into a throwaway encrypted store and report.
        .executableTarget(
            name: "SpiderSpike",
            dependencies: ["SpiderNet", "SpiderSync", "SpiderStore", "SpiderPrivacy"]
        ),
        .testTarget(name: "SpiderPrivacyTests", dependencies: ["SpiderPrivacy"]),
        .testTarget(name: "SpiderStoreTests", dependencies: ["SpiderStore"]),
        .testTarget(name: "SpiderSyncTests", dependencies: ["SpiderSync", "SpiderNet", "SpiderStore"]),
        .testTarget(name: "SpiderAITests", dependencies: ["SpiderAI", "SpiderNet", "SpiderSync", "SpiderStore"]),
        .testTarget(name: "SpiderTUITests", dependencies: ["SpiderTUI"]),
        .testTarget(name: "SpiderMCPTests", dependencies: ["SpiderMCP", "SpiderStore", "SpiderSync"]),
        .testTarget(
            name: "SpiderIntegrationTests",
            dependencies: ["SpiderSync", "SpiderNet", "SpiderStore", .product(name: "SwiftMail", package: "SwiftMail")]
        ),
        .testTarget(
            name: "SpiderMIMEEvalTests",
            dependencies: [.product(name: "SwiftMail", package: "SwiftMail")]
        ),
    ]
)
