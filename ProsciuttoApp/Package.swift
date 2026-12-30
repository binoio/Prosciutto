// swift-tools-version: 6.0
import PackageDescription

// ProsciuttoCore holds everything that does not need AppKit/SwiftUI:
// models, MIME/Base64URL codecs, PKCE & Google OAuth2 client, Gmail & People
// REST clients, unified mailbox aggregation, contact autocomplete, and local
// disk caching. It builds and tests on Linux (which CI runs in a container).
// The Prosciutto SwiftUI app target is macOS-only.

var targets: [Target] = [
    .target(
        name: "ProsciuttoCore",
        path: "Sources/ProsciuttoCore"
    ),
    .testTarget(
        name: "ProsciuttoCoreTests",
        dependencies: ["ProsciuttoCore"],
        path: "Tests/ProsciuttoCoreTests"
    )
]

var products: [Product] = [
    .library(name: "ProsciuttoCore", targets: ["ProsciuttoCore"])
]

var dependencies: [Package.Dependency] = []

#if os(macOS)
// Sparkle ships as a binary xcframework, so it is only declared on macOS.
dependencies.append(.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"))

targets += [
    .executableTarget(
        name: "Prosciutto",
        dependencies: [
            "ProsciuttoCore",
            .product(name: "Sparkle", package: "Sparkle")
        ],
        path: "Sources/Prosciutto",
        resources: [
            .process("Resources")
        ],
        linkerSettings: [
            // Sparkle.framework is embedded in Contents/Frameworks by Scripts/bundle.sh
            .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
        ]
    ),
    .testTarget(
        name: "ProsciuttoTests",
        dependencies: ["Prosciutto", "ProsciuttoCore"],
        path: "Tests/ProsciuttoTests"
    )
]
products.append(.executable(name: "Prosciutto", targets: ["Prosciutto"]))
#endif

let package = Package(
    name: "Prosciutto",
    platforms: [
        .macOS(.v14)
    ],
    products: products,
    dependencies: dependencies,
    targets: targets
)
