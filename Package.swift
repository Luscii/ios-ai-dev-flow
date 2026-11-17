// swift-tools-version: 6.0
// dev-flow-work: the shared development flow, behind the `dev` command every project's scripts run. DevFlow is
// the engine: a ticket's stages, gates, candidates, reviews and PR, and the commands that read only git, gh,
// the task's state and the project's config. DevFlowApple adds the Apple platform commands: build, test, run,
// generate, simulators, Sourcery, SwiftGen and the formatters. A project's thin Scripts/Tool package depends
// on one or both, by exact tag, and the `dev` executable here serves the framework's own flow.
import PackageDescription

let package: Package = .init(
  name: "dev-flow-work",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "DevFlow", targets: ["DevFlow"]),
    .library(name: "DevFlowApple", targets: ["DevFlowApple"]),
    .executable(name: "dev", targets: ["dev"]),
  ],
  targets: [
    .target(name: "TaskEngine"),
    .target(name: "DevFlow", dependencies: ["TaskEngine"]),
    .target(name: "DevFlowApple", dependencies: ["DevFlow"]),
    .executableTarget(name: "dev", dependencies: ["DevFlow", "DevFlowApple"]),
    .testTarget(name: "TaskEngineTests", dependencies: ["TaskEngine"]),
    .testTarget(name: "DevFlowTests", dependencies: ["DevFlow", "TaskEngine"]),
    .testTarget(name: "DevFlowAppleTests", dependencies: ["DevFlowApple", "DevFlow"]),
  ],
)
