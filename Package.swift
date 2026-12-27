// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Financy",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Financy", targets: ["Financy"]),
        .executable(name: "financy-mcp", targets: ["FinancyMCP"]),
        .library(name: "FinanceCore", targets: ["FinanceCore"])
    ],
    targets: [
        .target(name: "FinanceCore"),
        .executableTarget(name: "Financy", dependencies: ["FinanceCore"]),
        .executableTarget(name: "FinancyMCP", dependencies: ["FinanceCore"]),
        .executableTarget(
            name: "EngineChecks", dependencies: ["FinanceCore"], path: "Tests/EngineChecks",
            // The checks' own code isn't optimised, even in release: that takes longer to build than the whole engine, and
            // the checks run no faster for it. The engine they check is still built as it's released.
            swiftSettings: [.unsafeFlags(["-Onone"], .when(configuration: .release))],
            plugins: ["CheckListPlugin"]
        ),
        // Writes EngineChecks' list of checks types from its files, so adding a checks file needs no other edit.
        .executableTarget(name: "CheckListGen", path: "Tests/CheckListGen"),
        .plugin(name: "CheckListPlugin", capability: .buildTool(), dependencies: ["CheckListGen"], path: "Tests/CheckListPlugin")
    ]
)
