// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Ping",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0"),
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0")
    ],
    targets: [
        // QuickJS (quickjs-ng 0.10.1, MIT) — runs pre-request / post-response / test scripts.
        .target(
            name: "CQuickJS",
            path: "Sources/CQuickJS",
            exclude: ["LICENSE"],
            cSettings: [
                .define("_GNU_SOURCE"),
                .unsafeFlags(["-w", "-O2", "-funsigned-char"]),
            ]
        ),
        .executableTarget(
            name: "Ping",
            dependencies: ["Yams", "SwiftTerm", "CQuickJS"],
            path: "Sources/Ping"
        )
    ]
)
