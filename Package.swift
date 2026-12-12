// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Rynamic",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Rynamic", targets: ["Rynamic"]),
        // Dimuat oleh /usr/bin/perl (bukan oleh Rynamic) untuk membaca "now playing".
        .library(name: "MediaRemoteAdapter", type: .dynamic, targets: ["MediaRemoteAdapter"]),
    ],
    targets: [
        .executableTarget(
            name: "Rynamic",
            path: "Sources/Rynamic",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(
            name: "MediaRemoteAdapter",
            path: "Vendor/MediaRemoteAdapter",
            exclude: ["LICENSE"],
            publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-fobjc-arc"])],
            linkerSettings: [.linkedFramework("Foundation"), .linkedFramework("AppKit")]
        ),
    ]
)
