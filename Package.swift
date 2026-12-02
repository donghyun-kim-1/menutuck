// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MenuTuck",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MenuTuck", targets: ["MenuTuck"]),
        .library(name: "MenuTuckCore", targets: ["MenuTuckCore"]),
    ],
    targets: [
        // Pure, side-effect-free logic: section math, matching, policies, settings.
        // Everything here is unit tested and never touches AppKit, AX or the window server.
        .target(name: "MenuTuckCore"),

        // Objective-C bridge to the undocumented macOS 27 menu bar assessment mode.
        // Looked up at run time; nothing private is linked.
        .target(
            name: "MenuTuckPrivate",
            cSettings: [.unsafeFlags(["-fobjc-arc"])]
        ),

        // The menu bar app. Swift 5 language mode because the Accessibility and
        // Carbon C APIs hand out non-Sendable CF types.
        .executableTarget(
            name: "MenuTuck",
            dependencies: ["MenuTuckCore", "MenuTuckPrivate"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),

        .testTarget(name: "MenuTuckCoreTests", dependencies: ["MenuTuckCore"]),
    ]
)
