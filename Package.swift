// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ReplayCap",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ReplayCap", targets: ["ReplayCap"]),
        // Library product consumed by the Xcode wrapper project
        // (AppStore/ReplayCap.xcodeproj), whose app target compiles
        // Sources/App itself and links these modules.
        .library(
            name: "ReplayCapKit",
            targets: ["Branding", "Localization", "Capture", "Encode", "RingBuffer", "Save", "Audio", "UI", "Hotkeys", "Feedback", "CompanionServer"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-collections.git", from: "1.1.0"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "3.1.0"),
        .package(url: "https://github.com/sindresorhus/Defaults", from: "9.0.0")
    ],
    targets: [
        .executableTarget(
            name: "ReplayCap",
            dependencies: [
                "Branding", "Localization", "Capture", "Encode", "RingBuffer", "Save", "Audio", "UI", "Hotkeys", "Feedback", "CompanionServer",
                .product(name: "Defaults", package: "Defaults")
            ],
            path: "Sources/App",
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .target(
            name: "Branding",
            path: "Sources/Branding"
        ),
        .target(
            name: "Localization",
            path: "Sources/Localization",
            resources: [.process("Resources")]
        ),
        .target(
            name: "Capture",
            dependencies: ["Branding", "Localization"],
            path: "Sources/Capture",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreImage")
            ]
        ),
        .target(
            name: "Encode",
            path: "Sources/Encode",
            linkerSettings: [
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia")
            ]
        ),
        .target(
            name: "RingBuffer",
            dependencies: [.product(name: "DequeModule", package: "swift-collections")],
            path: "Sources/RingBuffer",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreMedia")
            ]
        ),
        .target(
            name: "Save",
            dependencies: [
                "Branding",
                "Localization",
                "RingBuffer",
                .product(name: "DequeModule", package: "swift-collections")
            ],
            path: "Sources/Save",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia")
            ]
        ),
        .target(
            name: "Audio",
            dependencies: ["ObjCExceptionCatcher"],
            path: "Sources/Audio",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("ScreenCaptureKit")
            ]
        ),
        .target(
            name: "UI",
            dependencies: [
                "Branding",
                "Localization",
                "Audio",
                "Capture",
                "Save",
                "Hotkeys",
                "CompanionServer",
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
                .product(name: "Defaults", package: "Defaults")
            ],
            path: "Sources/UI",
            linkerSettings: [
                .linkedFramework("VideoToolbox")
            ]
        ),
        .target(
            name: "Hotkeys",
            dependencies: [
                "Localization",
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")
            ],
            path: "Sources/Hotkeys"
        ),
        .target(
            name: "Feedback",
            dependencies: ["Branding", "Localization"],
            path: "Sources/Feedback",
            linkerSettings: [
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AppKit"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .target(
            name: "ObjCExceptionCatcher",
            path: "Sources/ObjCExceptionCatcher"
        ),
        .target(
            name: "CompanionServer",
            dependencies: [
                "Branding",
                "Localization",
                .product(name: "Defaults", package: "Defaults")
            ],
            path: "Sources/CompanionServer",
            linkerSettings: [
                .linkedFramework("Network"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("VideoToolbox")
            ]
        ),
        .testTarget(name: "RingBufferTests", dependencies: ["RingBuffer"], path: "Tests/RingBufferTests"),
        .testTarget(name: "EncoderTests", dependencies: ["Encode"], path: "Tests/EncoderTests"),
        .testTarget(name: "SavePipelineTests", dependencies: ["Save", "RingBuffer", "Encode", "UI", "Audio"], path: "Tests/SavePipelineTests"),
        .testTarget(name: "CaptureTests", dependencies: ["Capture"], path: "Tests/CaptureTests"),
        .testTarget(name: "AudioTests", dependencies: ["Audio", "ObjCExceptionCatcher"], path: "Tests/AudioTests"),
        .testTarget(name: "UITests", dependencies: ["UI", "Localization"], path: "Tests/UITests"),
        .testTarget(name: "LocalizationTests", dependencies: ["Localization"], path: "Tests/LocalizationTests"),
        .testTarget(name: "CompanionServerTests", dependencies: ["CompanionServer", "Localization"], path: "Tests/CompanionServerTests")
    ]
)
