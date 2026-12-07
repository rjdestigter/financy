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
        .executableTarget(name: "EngineChecks", dependencies: ["FinanceCore"], path: "Tests/EngineChecks")
    ]
)
