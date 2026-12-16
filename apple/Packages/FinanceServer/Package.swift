// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "FinanceServer",
  defaultLocalization: "es",
  platforms: [.iOS("26.4"), .macOS("26.4")],
  products: [.library(name: "FinanceServer", targets: ["FinanceServer"])],
  dependencies: [.package(path: "../FinanceCore")],
  targets: [
    .target(name: "FinanceServer", dependencies: ["FinanceCore"]),
    .testTarget(name: "FinanceServerTests", dependencies: ["FinanceServer"])
  ]
)
