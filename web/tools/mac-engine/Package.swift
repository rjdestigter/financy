// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacEngine",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "Financy", path: "../../..")],
    targets: [.executableTarget(name: "MacForecast", dependencies: [.product(name: "FinanceCore", package: "Financy")])]
)
