// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HTZPackages",
    platforms: [
        .iOS(.v16)
    ],
    products: [
        .library(name: "HTZAudio", targets: ["HTZAudio"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .library(name: "NetworkKit", targets: ["NetworkKit"]),
        .library(name: "AcademyNetwork", targets: ["AcademyNetwork"]),
        .library(name: "Home", targets: ["Home"]),
        .library(name: "PlayerFeature", targets: ["PlayerFeature"]),
        .library(name: "AuthFeature", targets: ["AuthFeature"]),
        .library(name: "QuickNotesCore", targets: ["QuickNotesCore"]),
        .library(name: "QuickNotes", targets: ["QuickNotes"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.10.0"),
        .package(url: "https://github.com/Moya/Moya.git", from: "15.0.0"),
    ],
    targets: [
        .target(
            name: "HTZAudio",
            dependencies: [],
            path: "HTZAudio/Sources/HTZAudio"
        ),
        .target(
            name: "PlayerFeature",
            dependencies: [
                "HTZAudio",
                "DesignSystem",
                "NetworkKit",
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ],
            path: "Features/Player/Sources/PlayerFeature"
        ),
        .target(
            name: "DesignSystem",
            dependencies: [],
            path: "DesignSystem/Sources/DesignSystem",
            resources: [.process("Resources")]
        ),
        .target(
            name: "NetworkKit",
            dependencies: [
                .product(name: "Moya", package: "Moya"),
                .product(name: "CombineMoya", package: "Moya"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ],
            path: "NetworkKit/Sources/NetworkKit",
            // 保证 Debug 配置下 `#if DEBUG`（广州默认主机等）一定生效，不依赖 Xcode 是否给 SPM 注入 DEBUG。
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "AcademyNetwork",
            dependencies: [
                "NetworkKit",
                .product(name: "Moya", package: "Moya"),
                .product(name: "CombineMoya", package: "Moya"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ],
            path: "AcademyNetwork/Sources/AcademyNetwork",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "Home",
            dependencies: [
                "NetworkKit",
                "DesignSystem",
                "HTZAudio",
                "PlayerFeature", // Add PlayerFeature dependency
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ],
            path: "Features/Home/Sources/Home"
        ),
        .testTarget(
            name: "NetworkKitTests",
            dependencies: ["NetworkKit", .product(name: "Moya", package: "Moya")],
            path: "NetworkKit/Tests/NetworkKitTests"
        ),
        .testTarget(
            name: "HomeTests",
            dependencies: ["Home"],
            path: "Features/Home/Tests/HomeTests"
        ),
        .target(
            name: "AuthFeature",
            dependencies: [
                "NetworkKit",
                "DesignSystem",
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ],
            path: "Features/Auth/Sources/AuthFeature"
        ),
        .testTarget(
            name: "AuthTests",
            dependencies: ["AuthFeature"],
            path: "Features/Auth/Tests/AuthTests"
        ),
        .target(
            name: "QuickNotesCore",
            dependencies: [],
            path: "QuickNotesCore/Sources/QuickNotesCore"
        ),
        .testTarget(
            name: "QuickNotesCoreTests",
            dependencies: ["QuickNotesCore"],
            path: "QuickNotesCore/Tests/QuickNotesCoreTests"
        ),
        .target(
            name: "AlarmSounds",
            path: "Features/QuickNotes/Sources/AlarmSounds",
            resources: [.copy("Tones")]
        ),
        .target(
            name: "QuickNotes",
            dependencies: [
                "AlarmSounds",
                "QuickNotesCore",
                "NetworkKit",
                "AcademyNetwork",
                "DesignSystem",
                "Home",
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ],
            path: "Features/QuickNotes/Sources/QuickNotes",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "QuickNotesTests",
            dependencies: ["QuickNotes"],
            path: "Features/QuickNotes/Tests/QuickNotesTests"
        ),
        .testTarget(
            name: "PlayerFeatureTests",
            dependencies: ["PlayerFeature"],
            path: "Features/Player/Tests/PlayerFeatureTests"
        ),
    ]
)
