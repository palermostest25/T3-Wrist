// swift-tools-version: 6.0
import PackageDescription

// One package at the repository root, one target per folder in packages/.
// The Xcode project consumes these products; Linux builds and tests everything except DesignSystem's views.
let package = Package(
    name: "WristKit",
    platforms: [.iOS(.v18), .watchOS(.v11), .macOS(.v15)],
    products: [
        .library(name: "T3Models", targets: ["T3Models"]),
        .library(name: "T3Authentication", targets: ["T3Authentication"]),
        .library(name: "T3Client", targets: ["T3Client"]),
        .library(name: "SharedStorage", targets: ["SharedStorage"]),
        .library(name: "WristCore", targets: ["WristCore"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .executable(name: "wrist-probe", targets: ["wrist-probe"]),
    ],
    dependencies: [
        // Only linked on Linux, where CryptoKit does not exist.
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
    ],
    targets: [
        .target(name: "T3Models", path: "packages/T3Models"),
        .target(
            name: "T3Authentication",
            dependencies: [
                "T3Models",
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ],
            path: "packages/T3Authentication"
        ),
        .target(name: "T3Client", dependencies: ["T3Models"], path: "packages/T3Client"),
        .target(name: "SharedStorage", dependencies: ["T3Models"], path: "packages/SharedStorage"),
        .target(
            name: "WristCore",
            dependencies: ["T3Models", "T3Authentication", "T3Client", "SharedStorage"],
            path: "packages/WristCore"
        ),
        .target(name: "DesignSystem", dependencies: ["T3Models"], path: "packages/DesignSystem"),
        .executableTarget(
            name: "wrist-probe",
            dependencies: ["T3Models", "T3Authentication", "T3Client", "WristCore", "SharedStorage"],
            path: "packages/wrist-probe"
        ),
        .testTarget(name: "T3ModelsTests", dependencies: ["T3Models"], path: "tests/T3ModelsTests"),
        .testTarget(name: "T3AuthenticationTests", dependencies: ["T3Authentication"], path: "tests/T3AuthenticationTests"),
        .testTarget(name: "T3ClientTests", dependencies: ["T3Client", "T3Models"], path: "tests/T3ClientTests"),
        .testTarget(name: "WristCoreTests", dependencies: ["WristCore", "T3Client", "T3Models", "SharedStorage"], path: "tests/WristCoreTests"),
    ],
    swiftLanguageModes: [.v6]
)
