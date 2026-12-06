// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NotePlusPlus",
    platforms: [
        .macOS(.v11)
    ],
    products: [
        .executable(name: "NotePlusPlus", targets: ["NotePlusPlus"]),
        .library(name: "NotePlusCore", targets: ["NotePlusCore"]),
        .library(name: "CScintillaBridge", targets: ["CScintillaBridge"])
    ],
    targets: [
        .target(
            name: "CScintillaBridge",
            path: "Sources/CScintillaBridge",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include"),
                .define("NP_SCINTILLA_DISABLED")
            ]
        ),
        .target(
            name: "NotePlusCore",
            dependencies: [],
            path: "Sources/NotePlusCore"
        ),
        .target(
            name: "NotePlusPlus",
            dependencies: ["NotePlusCore", "CScintillaBridge"],
            path: "Sources/NotePlusPlus"
        ),
        .testTarget(
            name: "NotePlusPlusTests",
            dependencies: ["NotePlusCore"],
            path: "Tests/NotePlusPlusTests"
        )
    ]
)
