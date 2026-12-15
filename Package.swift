// swift-tools-version: 6.0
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
        .library(name: "VxHubRevenueCat", targets: ["VxHubRevenueCat"]),
        .library(name: "VxHubFirebase", targets: ["VxHubFirebase"]),
        .library(name: "VxHubAppsFlyer", targets: ["VxHubAppsFlyer"]),
        .library(name: "VxHubFacebook", targets: ["VxHubFacebook"]),
        .library(name: "VxHubGoogleSignIn", targets: ["VxHubGoogleSignIn"]),
        .library(name: "VxHubMedia", targets: ["VxHubMedia"]),
    ],
    dependencies: [
        .package(url: "https://github.com/RevenueCat/purchases-ios-spm", from: "5.110.0"),
        .package(url: "https://github.com/firebase/firebase-ios-sdk", from: "13.3.0"),
        .package(url: "https://github.com/evgenyneu/keychain-swift", from: "24.0.0"),
        .package(url: "https://github.com/AppsFlyerSDK/AppsFlyerFramework", from: "7.1.0"),
        // Not 18.1.0 to 19.0.1: they can send an all-zero advertiser id after the user allows tracking, and their
        // arm64e slice can stop the app from launching on iOS 17 and 18. Both are fixed in 19.1.0; move to it then.
        .package(url: "https://github.com/facebook/facebook-ios-sdk", "18.0.3"..<"18.1.0"),
        .package(url: "https://github.com/google/GoogleSignIn-iOS.git", from: "10.1.0"),
        .package(url: "https://github.com/SDWebImage/SDWebImage", from: "5.21.7"),
        .package(url: "https://github.com/airbnb/lottie-spm.git", from: "4.6.1"),
    ],
    targets: [
        // MARK: - Core
        .target(
            name: "VxHubCore",
            dependencies: [
                .product(name: "KeychainSwift", package: "keychain-swift"),
            ],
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

        // MARK: - Satellite Modules
        .target(
            name: "VxHubRevenueCat",
            dependencies: [
                "VxHubCore",
                .product(name: "RevenueCat", package: "purchases-ios-spm"),
            ],
            path: "Sources/VxHubRevenueCat"
        ),
        .target(
            name: "VxHubFirebase",
            dependencies: [
                "VxHubCore",
                .product(name: "FirebaseAnalytics", package: "firebase-ios-sdk"),
                .product(name: "FirebaseCore", package: "firebase-ios-sdk"),
                .product(name: "FirebaseAuth", package: "firebase-ios-sdk"),
                .product(name: "FirebaseMessaging", package: "firebase-ios-sdk"),
            ],
            path: "Sources/VxHubFirebase"
        ),
        .target(
            name: "VxHubAppsFlyer",
            dependencies: [
                "VxHubCore",
                .product(name: "AppsFlyerLib", package: "AppsFlyerFramework", condition: .when(platforms: [.iOS])),
            ],
            path: "Sources/VxHubAppsFlyer"
        ),
        .target(
            name: "VxHubFacebook",
            dependencies: [
                "VxHubCore",
                .product(name: "FacebookCore", package: "facebook-ios-sdk", condition: .when(platforms: [.iOS])),
            ],
            path: "Sources/VxHubFacebook"
        ),
        .target(
            name: "VxHubGoogleSignIn",
            dependencies: [
                "VxHubCore",
                .product(name: "GoogleSignIn", package: "GoogleSignIn-iOS"),
            ],
            path: "Sources/VxHubGoogleSignIn"
        ),
        .target(
            name: "VxHubMedia",
            dependencies: [
                "VxHubCore",
                .product(name: "SDWebImage", package: "SDWebImage"),
                .product(name: "Lottie", package: "lottie-spm"),
            ],
            path: "Sources/VxHubMedia"
        ),

        // MARK: - Full Bundle (marketer: light mode plus attribution, Google Sign-In and media)
        .target(
            name: "VxHub",
            dependencies: [
                "VxHubCore",
                "VxHubRevenueCat",
                "VxHubFirebase",
                "VxHubAppsFlyer",
                "VxHubFacebook",
                "VxHubGoogleSignIn",
                "VxHubMedia",
            ],
            path: "Sources/VxHub"
        ),

        // MARK: - Tests
        .testTarget(
            name: "VxHubTests",
            dependencies: ["VxHub"],
            path: "Tests/VxHubTests",
            // Tests VxHubBanner, which this branch does not build.
            exclude: ["Managers/VxBannerManagerTests.swift"]
        ),
    ]
)
