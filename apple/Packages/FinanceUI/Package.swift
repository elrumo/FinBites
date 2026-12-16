// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "FinanceUI",
  defaultLocalization: "es",
  platforms: [.iOS("26.4"), .macOS("26.4")],
  products: [.library(name: "FinanceUI", targets: ["FinanceUI"])],
  dependencies: [.package(path: "../FinanceCore")],
  targets: [
    .target(name: "FinanceUI", dependencies: ["FinanceCore"]),
    .testTarget(name: "FinanceUITests", dependencies: ["FinanceUI"])
  ]
)
