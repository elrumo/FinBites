// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "FinanceCore",
  defaultLocalization: "es",
  platforms: [.iOS("26.4"), .macOS("26.4")],
  products: [.library(name: "FinanceCore", targets: ["FinanceCore"])],
  targets: [
    .target(name: "FinanceCore", resources: [.process("Resources")]),
    .testTarget(name: "FinanceCoreTests", dependencies: ["FinanceCore"]),
  ]
)
