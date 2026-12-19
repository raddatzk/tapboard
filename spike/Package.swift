// swift-tools-version: 6.0
// Throwaway spike for tapboard (see ../docs/CONCEPT.md, "Notes for building with Claude Code").
import PackageDescription

let package = Package(
    name: "tapspike",
    platforms: [.macOS(.v15)],
    targets: [
        // C shim: loads the private MultitouchSupport.framework with dlopen and
        // declares MTTouch with a guaranteed C layout.
        .target(name: "CMultitouch"),
        .executableTarget(
            name: "tapspike",
            dependencies: ["CMultitouch"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
