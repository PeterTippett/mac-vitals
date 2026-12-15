// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacVitals",
    platforms: [.macOS(.v14)],
    targets: [
        // C shims: SMC (fans, power), the HID sensor hub (temperatures),
        // per-process usage and per-core CPU ticks.
        .target(
            name: "CVitals",
            path: "Sources/CVitals",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]
        ),
        // Everything that reads the machine. No UI.
        .target(
            name: "VitalsCore",
            dependencies: ["CVitals"],
            path: "Sources/VitalsCore",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        // The app: window + menu bar.
        .executableTarget(
            name: "MacVitals",
            dependencies: ["VitalsCore"],
            path: "Sources/MacVitals"
        ),
        // A command-line dump of one reading, for checking the sensors.
        .executableTarget(
            name: "vitals-probe",
            dependencies: ["VitalsCore"],
            path: "Sources/vitals-probe"
        ),
        // Scan and clean disk space from the command line.
        .executableTarget(
            name: "vitals-disk",
            dependencies: ["VitalsCore"],
            path: "Sources/vitals-disk"
        ),
        .testTarget(
            name: "VitalsCoreTests",
            dependencies: ["VitalsCore"],
            path: "Tests/VitalsCoreTests"
        ),
    ]
)
