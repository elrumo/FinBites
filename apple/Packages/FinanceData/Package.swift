// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "FinanceData",
  defaultLocalization: "es",
  platforms: [.iOS("26.4"), .macOS("26.4")],
  products: [.library(name: "FinanceData", targets: ["FinanceData"])],
  dependencies: [.package(path: "../FinanceCore"), .package(path: "../FinanceServer")],
  targets: [
    .target(name: "FinanceData", dependencies: ["FinanceCore", "FinanceServer"]),
    .testTarget(name: "FinanceDataTests", dependencies: ["FinanceData"]),
  ]
)
