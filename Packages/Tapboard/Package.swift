// swift-tools-version:6.2
import PackageDescription

// tapboard's logic as a local package, so it builds and tests without the app target
// (docs/CONCEPT.md, "Modules"). The app target in ../.. links these products.
let package = Package(
    name: "Tapboard",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "TapboardCore", targets: ["TapboardCore"]),
        .library(name: "MultitouchBridge", targets: ["MultitouchBridge"]),
        .library(name: "InputGate", targets: ["InputGate"]),
        .library(name: "Haptics", targets: ["Haptics"]),
        .library(name: "SystemControls", targets: ["SystemControls"]),
        .library(name: "Profiles", targets: ["Profiles"]),
        .library(name: "ActionRunner", targets: ["ActionRunner"]),
        .library(name: "MIDIOut", targets: ["MIDIOut"]),
        .library(name: "Scripting", targets: ["Scripting"]),
    ],
    dependencies: [
        // YAML for profiles (CONCEPT.md "Still to decide": the one dependency).
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.4.0"),
    ],
    targets: [
        // Pure Swift, no AppKit: touch model, geometry, recognizers. Tested against recorded traces.
        .target(name: "TapboardCore"),
        // C shim that loads the private MultitouchSupport.framework with dlopen. The only place
        // that touches the private framework (CONCEPT.md "Modules").
        .target(name: "CMultitouch"),
        .target(name: "MultitouchBridge", dependencies: ["TapboardCore", "CMultitouch"]),
        .target(name: "Haptics", dependencies: ["CMultitouch"]),
        // Event tap and cursor hold ("hold early, decide late", CONCEPT.md "Touch recognition").
        .target(name: "InputGate", dependencies: ["TapboardCore"]),
        // Volume (CoreAudio), brightness and keyboard light (private DisplayServices/CoreBrightness).
        .target(name: "SystemControls"),
        // YAML profiles: parsing, extends, matching the frontmost app; the preset catalog.
        .target(name: "Profiles", dependencies: ["TapboardCore", .product(name: "Yams", package: "Yams")]),
        .testTarget(name: "ProfilesTests", dependencies: ["Profiles", "TapboardCore"]),
        // Writes and checks presets/index.json, the catalog the app downloads (presets/README.md).
        .executableTarget(name: "tapboard-presets", dependencies: ["Profiles"]),
        // Performs actions: built-ins, keystrokes, Shortcuts, shell, AppleScript, URLs.
        .target(name: "ActionRunner", dependencies: ["TapboardCore", "SystemControls"]),
        // The virtual MIDI source "tapboard" (CONCEPT.md v0.4).
        .target(name: "MIDIOut"),
        .testTarget(name: "MIDIOutTests", dependencies: ["MIDIOut"]),
        // JavaScript actions (CONCEPT.md v0.5), JavaScriptCore from the OS.
        .target(name: "Scripting", dependencies: ["TapboardCore"]),
        .testTarget(name: "ScriptingTests", dependencies: ["Scripting", "TapboardCore"]),
        .testTarget(
            name: "TapboardCoreTests",
            dependencies: ["TapboardCore"],
            resources: [.copy("Traces")]
        ),
    ]
)
