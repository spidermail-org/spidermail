// swift-tools-version:6.1
// Vendored GRDB v7.12.1 (https://github.com/groue/GRDB.swift), MIT licence (see LICENSE).
// Modified for spider-mail: built against SQLCipher (GRDB+SQLCipher steps from upstream Package.swift),
// tests/docs/Xcode projects removed. To update: re-clone the new tag and reapply these edits.

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .define("SQLITE_ENABLE_FTS5"),
    .define("SQLITE_ENABLE_SNAPSHOT"),
    .define("SQLITE_HAS_CODEC"),
    .define("SQLCipher"),
    .enableUpcomingFeature("MemberImportVisibility"),
]
let cSettings: [CSetting] = [.define("SQLITE_HAS_CODEC")]

let package = Package(
    name: "GRDB",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "GRDB", targets: ["GRDB"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sqlcipher/SQLCipher.swift.git", exact: "4.20.0"),
    ],
    targets: [
        .target(
            name: "GRDBSQLCipher",
            dependencies: [.product(name: "SQLCipher", package: "SQLCipher.swift")]
        ),
        .target(
            name: "GRDB",
            dependencies: [
                .product(name: "SQLCipher", package: "SQLCipher.swift"),
                .target(name: "GRDBSQLCipher"),
            ],
            path: "GRDB",
            resources: [.copy("PrivacyInfo.xcprivacy")],
            cSettings: cSettings,
            swiftSettings: swiftSettings
        ),
    ]
)
