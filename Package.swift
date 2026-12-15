// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Financy",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Financy", targets: ["Financy"]),
        .executable(name: "financy-mcp", targets: ["FinancyMCP"]),
        .library(name: "FinanceCore", targets: ["FinanceCore"]),
        // Dynamic: the phone app loads it as libFinanceMobile.so (android/, scripts/android-libs.sh).
        .library(name: "FinanceMobile", type: .dynamic, targets: ["FinanceMobile"])
    ],
    targets: [
        .target(name: "FinanceCore"),
        // The phone app's only way in: JSON in and out over C functions, for JNI. Builds wherever FinanceCore does.
        .target(name: "FinanceMobile", dependencies: ["FinanceCore"]),
        .executableTarget(name: "Financy", dependencies: ["FinanceCore"]),
        .executableTarget(name: "FinancyMCP", dependencies: ["FinanceCore"]),
        .executableTarget(name: "EngineChecks", dependencies: ["FinanceCore", "FinanceMobile"], path: "Tests/EngineChecks")
    ]
)
