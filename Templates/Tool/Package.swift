// swift-tools-version: 6.0
// The project's command-line tool, behind every script in Scripts/: a thin package on dev-flow-work, pinned by exact
// tag, whose `tool` executable registers the framework's commands and the project's own, and which Scripts/dev
// builds on first use and runs as `dev`. (A product or target named `dev` would clash with the framework's.) DEV_FLOW_PATH names a folder of the framework's sources to build against instead of the tag, to
// try a change before it's tagged: the bootstrap passes it through, and nothing about it is committed. The name
// keeps the identity a checkout of any folder name would lose.
import Foundation
import PackageDescription

let devFlow: Package.Dependency =
  if let path = ProcessInfo.processInfo.environment["DEV_FLOW_PATH"], path.isEmpty == false {
    .package(name: "dev-flow-work", path: path)
  } else {
    .package(url: "https://github.com/javierjosefernandes/dev-flow-work.git", exact: "9.0.0")
  }

let package: Package = .init(
  name: "Tool",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "tool", targets: ["tool"])
  ],
  dependencies: [devFlow],
  targets: [
    .executableTarget(
      name: "tool",
      dependencies: [
        .product(name: "DevFlow", package: "dev-flow-work"),
        .product(name: "DevFlowApple", package: "dev-flow-work"),
      ],
    )
  ],
)
