// swift-tools-version: 6.0
// The project's command-line tool, behind every script in Scripts/: a thin package on dev-flow, pinned by exact
// tag, whose `dev` executable registers the framework's commands and the project's own. Scripts/dev builds it on
// first use. DEV_FLOW_PATH names a folder of the framework's sources to build against instead of the tag, to
// try a change before it's tagged: the bootstrap passes it through, and nothing about it is committed. The name
// keeps the identity a checkout of any folder name would lose.
import Foundation
import PackageDescription

let devFlow: Package.Dependency =
  if let path = ProcessInfo.processInfo.environment["DEV_FLOW_PATH"], path.isEmpty == false {
    .package(name: "dev-flow", path: path)
  } else {
    .package(url: "https://github.com/javierjosefernandes/dev-flow.git", exact: "1.0.0")
  }

let package: Package = .init(
  name: "Tool",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "dev", targets: ["dev"])
  ],
  dependencies: [devFlow],
  targets: [
    .executableTarget(
      name: "dev",
      dependencies: [
        .product(name: "DevFlow", package: "dev-flow"),
        .product(name: "DevFlowApple", package: "dev-flow"),
      ],
    )
  ],
)
