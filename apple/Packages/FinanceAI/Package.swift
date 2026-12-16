// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "FinanceAI",
  defaultLocalization: "es",
  platforms: [.iOS("26.4"), .macOS("26.4")],
  products: [.library(name: "FinanceAI", targets: ["FinanceAI"])],
  dependencies: [.package(path: "../FinanceCore")],
  targets: [
    .target(name: "FinanceAI", dependencies: ["FinanceCore"], resources: [.process("Resources")]),
    .testTarget(name: "FinanceAITests", dependencies: ["FinanceAI"]),
  ]
)
