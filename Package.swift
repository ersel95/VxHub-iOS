// swift-tools-version: 6.1
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "VxHub",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v16),
        .macOS(.v14)
    ],
    products: [
        .library(name: "VxHub", targets: ["VxHub"]),
        .library(name: "VxHubCore", targets: ["VxHubCore"]),
        .library(name: "VxHubFirebase", targets: ["VxHubFirebase"]),
    ],
    // Off unless the app asks for it: an optional product alone would still make every app download Firebase
    // and the packages it needs.
    traits: [
        .trait(name: "Firebase", description: "Firebase Analytics and push for the VxHubFirebase product"),
    ],
    dependencies: [
        .package(url: "https://github.com/firebase/firebase-ios-sdk", from: "11.4.0"),
    ],
    targets: [
        // MARK: - Core (no external dependencies in light mode)
        .target(
            name: "VxHubCore",
            dependencies: [],
            path: "Sources/VxHubCore",
            resources: [
                .copy("Network/mTLS/vx_mtls_certificate.p12"),
                .copy("Resources/VxInfo-STAGE.plist"),
                .copy("Resources/VxInfo-PROD.plist"),
                .process("Resources/Media.xcassets"),
                .process("Resources/en.lproj"),
                .process("Resources/PrivacyInfo.xcprivacy")
            ]
        ),

        // MARK: - Optional Satellite Module (needs the trait)
        .target(
            name: "VxHubFirebase",
            dependencies: [
                "VxHubCore",
                // Without the part that reads the advertising identifier: this variant does not track.
                .product(name: "FirebaseAnalyticsWithoutAdIdSupport", package: "firebase-ios-sdk", condition: .when(traits: ["Firebase"])),
                .product(name: "FirebaseCore", package: "firebase-ios-sdk", condition: .when(traits: ["Firebase"])),
                .product(name: "FirebaseMessaging", package: "firebase-ios-sdk", condition: .when(traits: ["Firebase"])),
            ],
            path: "Sources/VxHubFirebase"
        ),

        // MARK: - Full Bundle (no purchases: the core alone)
        .target(
            name: "VxHub",
            dependencies: [
                "VxHubCore",
            ],
            path: "Sources/VxHub"
        ),

        // MARK: - Tests
        .testTarget(
            name: "VxHubTests",
            dependencies: ["VxHub"],
            path: "Tests/VxHubTests",
            // Tests VxHubBanner, which light mode does not build.
            exclude: ["Managers/VxBannerManagerTests.swift"]
        ),
        // Apart from the others, so that those run in a process without VxHubFirebase.
        .testTarget(
            name: "VxHubFirebaseTests",
            dependencies: ["VxHubFirebase"],
            path: "Tests/VxHubFirebaseTests"
        ),
    ]
)
