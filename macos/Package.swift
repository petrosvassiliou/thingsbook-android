// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ThingsbookMac",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ThingsbookCore",
            targets: ["ThingsbookCore"]
        ),
        .executable(
            name: "Thingsbook",
            targets: ["ThingsbookMac"]
        ),
        .executable(
            name: "ThingsbookWidgets",
            targets: ["ThingsbookWidgets"]
        ),
        .executable(
            name: "ThingsbookShare",
            targets: ["ThingsbookShare"]
        )
    ],
    targets: [
        .target(
            name: "ThingsbookCore",
            path: "Sources/ThingsbookCore",
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedLibrary("z"),
                .linkedFramework("Security"),
                .linkedFramework("IOKit"),
                .linkedFramework("Network"),
                .linkedFramework("EventKit"),
                .linkedFramework("LocalAuthentication"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "ThingsbookMac",
            dependencies: ["ThingsbookCore"],
            path: "Sources/ThingsbookMac",
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("AppIntents"),
                .linkedFramework("WidgetKit"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Speech"),
                .linkedFramework("AVFoundation")
            ]
        ),
        .executableTarget(
            name: "ThingsbookWidgets",
            dependencies: ["ThingsbookCore"],
            path: "Sources/ThingsbookWidgets",
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("WidgetKit"),
                .linkedFramework("AppIntents"),
                .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])
            ]
        ),
        .executableTarget(
            name: "ThingsbookShare",
            dependencies: ["ThingsbookCore"],
            path: "Sources/ThingsbookShare",
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("WidgetKit"),
                .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])
            ]
        ),
        .testTarget(
            name: "ThingsbookCoreTests",
            dependencies: ["ThingsbookCore"],
            path: "Tests/ThingsbookCoreTests"
        )
    ]
)
