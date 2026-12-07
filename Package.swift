// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Finances",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Finances", targets: ["Finances"]),
        .executable(name: "finances-mcp", targets: ["FinancesMCP"]),
        .library(name: "FinanceCore", targets: ["FinanceCore"])
    ],
    targets: [
        .target(name: "FinanceCore"),
        .executableTarget(name: "Finances", dependencies: ["FinanceCore"]),
        .executableTarget(name: "FinancesMCP", dependencies: ["FinanceCore"]),
        .executableTarget(name: "EngineChecks", dependencies: ["FinanceCore"], path: "Tests/EngineChecks")
    ]
)
