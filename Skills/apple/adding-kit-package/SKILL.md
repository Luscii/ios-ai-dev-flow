---
name: adding-kit-package
description: Scaffold a new local Swift package (*Kit) with the exact conventions builds, mocks, and tests depend on. Use when the developer says "create a new Kit/package/module", "this deserves its own package", "split X into its own Kit", or when a new feature area doesn't fit any existing package.
---

# Adding a Kit Package

New packages must follow the exact conventions of existing packages or builds, mocks, and tests will silently break. Copy from the Kits every app has: `AnalyticsKit` is the smallest Kit with mocks, `BootstrapKit` the one with the most dependencies.

When `.dev/skills/adding-kit-package.md` exists, read it too: the project's own additions to this skill, such as a setting its manifests must leave out.

## Checklist

Replace `FooKit` / `Foo` with your package name throughout.

### 1. Create directory structure

```
FooKit/
├── Package.swift
├── Sources/FooKit/
│   ├── Infrastructure/          # DI plumbing
│   │   ├── FooModule.swift
│   │   └── ServiceContainer.swift
│   ├── Features/                # SwiftUI views by feature area
│   ├── Services/                # Business logic services
│   ├── Models/                  # DTOs, model extensions
│   ├── Navigation/              # Destination enums & sheet content views
│   └── Generated/               # Created by Sourcery — do not edit
└── Tests/FooKitTests/
```

Only create folders the package actually needs. See the `package-folder-structure` skill for the full convention.

If the package defines `// sourcery: AutoMockable` protocols, also add:

```
FooKit/
├── .sourcery.yml
├── SourceryTemplates/
│   └── AutoMockable.stencil     # Copy verbatim from AnalyticsKit
```

Not all packages need mocks — skip these if the package has no service protocols.

### 2. Package.swift

Match the existing manifests exactly: take the tools version, the platforms (the Mac too when the app ships there) and the `swiftSettings` from another Kit's `Package.swift`, since each project sets its own. The shape:

```swift
// swift-tools-version: <the other Kits'>
import PackageDescription

let package = Package(
  name: "FooKit",
  platforms: [.iOS("<the other Kits'>")],
  products: [
    .library(name: "FooKit", targets: ["FooKit"])
  ],
  dependencies: [
    .package(path: "../ModelKit"),
    .package(path: "../LocalizationKit"),
    .package(path: "../DesignKit"),
    // Add the shared navigation Kit if the package uses cross-module navigation
  ],
  targets: [
    .target(
      name: "FooKit",
      dependencies: [
        "ModelKit",
        "LocalizationKit",
        "DesignKit",
      ],
      swiftSettings: [
        .swiftLanguageMode(.v6),
        // and every upcoming feature the other Kits enable, such as StrictConcurrency
      ],
    ),
    .testTarget(
      name: "FooKitTests",
      dependencies: [
        "FooKit",
      ],
    ),
  ],
)
```

Critical: `.swiftLanguageMode(.v6)` and the upcoming features the other Kits enable are required, and nothing they leave out.

Declare each local package only when the regular target or test target directly imports its module.
Keep the package-level dependency list equal to the union of those external target dependencies; every
regular-target dependency must have a source import (including `#if DEBUG` preview imports), and
every test-target dependency must have a test import, except `FooKit` itself. Do not declare a
module merely because another Kit brings it in transitively: `./Scripts/kit-deps.sh` fails on both a missing and an unused declaration.

### 3. FooModule.swift

```swift
import SwiftUI

public enum FooModule {
  @MainActor
  public static func fooListView() -> some View {
    ServiceContainer.shared.makeFooListView()
  }

  public static var fooService: FooProviding {
    ServiceContainer.shared.fooService()
  }
}
```

View accessors must be `@MainActor` and return `some View`. Service/config accessors return protocol types and don't require `@MainActor`. Add `public import ModelKit` only when a public signature uses a ModelKit type, like `fooDetailView(for item: Item)`; see "Import Access Levels" in the `package-folder-structure` skill.

### 4. ServiceContainer.swift

```swift
internal import ModelKit

final class ServiceContainer: Sendable {
  static let shared = ServiceContainer()

  func localDataStore() -> DataStoring {
    ModelModule.localDataStore
  }

  func fooService() -> FooProviding {
    FooService(localDataStore: localDataStore())
  }

  // MARK: - View Factories

  @MainActor func makeFooListView() -> FooListView {
    FooListView(fooService: fooService())
  }
}
```

For the five container member patterns (factory `func` / `let` / `@MainActor lazy var` / `@MainActor var` / `Registrable<T>`) and the matching `Sendable`/`@unchecked Sendable` rules, follow the **`dependency-injection` skill** — most new packages only need plain factory `func`s as shown above.

### 5. .sourcery.yml (only if package has AutoMockable protocols)

```yaml
sources:
  - Sources
templates:
  - SourceryTemplates
output:
  path: Sources/FooKit/Generated
```

If protocols reference other modules' types, add args (see the `adding-mocked-protocol` skill for which one to use):

```yaml
args:
  autoMockablePlainImports: [SwiftData]
  autoMockableImports: [ModelKit]
```

### 6. SourceryTemplates/AutoMockable.stencil (only if package has AutoMockable protocols)

Copy verbatim from `AnalyticsKit/SourceryTemplates/AutoMockable.stencil`. Do not modify.

### 7. Register in Project.swift

Add to the `packages` array, alphabetically:

```swift
.local(path: "FooKit"),
```

Add the test target the way the other Kits' test targets are declared: with the project's helper when `Project.swift` has one, such as `kitTests("FooKit", dependencies: ["TestSupportKit"])`, or a target like theirs, with their destinations and bundle id prefix:

```swift
.target(
  name: "FooKitTests",
  destinations: [.iPhone, .iPad],
  product: .unitTests,
  bundleId: "<the other test targets' prefix>.FooKitTests",
  sources: ["FooKit/Tests/FooKitTests/**"],
  dependencies: [
    .package(product: "FooKit", type: .runtime),
    .package(product: "TestSupportKit", type: .runtime),
  ]
),
```

If the package should be in the main test suite, add `"FooKitTests"` to the `allTestTargets` array.

Mirror every `FooKitTests` dependency from `FooKit/Package.swift` in this `Project.swift` test
target, as `.package(product: "…", type: .runtime)` or in the helper's list. Keep both manifests exact: no transitive-only
links and no product the tests do not import.

### 8. Register in .swiftlint.yml and .swiftformat

Add the package's source dir to the `included:` list in the repo-root `.swiftlint.yml`
(keep it alphabetically sorted):

```yaml
  - "FooKit/Sources"
```

The lint gate (`./Scripts/check.sh`, strict mode) only lints paths in `included:`, so a
package left out is **silently never linted** — violations accumulate unseen until someone
adds it later. Conversely, when **deleting** a package, remove its `included:` entry (and any
empty leftover dir) so the list matches the packages on disk. To audit for drift, every
`*/Package.swift` whose dir has a `Sources/` should have a matching `included:` entry.

Add `FooModule` to `--preserved-property-types` in `.swiftformat`, alphabetically, so SwiftFormat keeps
`let x = FooModule.service` as it is instead of rewriting it as a `FooModule`-typed property.

### 9. Give it a layer

Add a `layer` line for the package to the Kit layer rules, `.dev/kit-dependencies.txt`: `foundation`, `shared`, `feature`, or `composition`. The layer decides which Kits the package may depend on, and which may depend on it. The rules are in the `package-folder-structure` skill, under "Kit Dependencies". `./Scripts/kit-deps.sh` fails on a Kit without a layer.

### 10. Wire it in

A feature Kit's views reach the app through BootstrapKit, the composition root, or through the project's navigation Kit when it has one: add the Kit there and present the feature's entry point from the root view or the navigation it adds.

### 11. Generate and verify

```bash
./Scripts/generate.sh    # Regenerate workspace
./Scripts/sourcery.sh    # Generate mocks
./Scripts/kit-deps.sh    # Check its dependencies against the layer rules
./Scripts/build.sh       # Verify it compiles (and --mac when the app ships on the Mac)
./Scripts/test.sh --kit FooKit
```

## Common Mistakes

- Leaving out an upcoming feature the other Kits enable, such as `StrictConcurrency` — compiles but may have runtime issues
- Missing `.sourcery.yml` args when referencing ModelKit types — generated mocks won't compile
- Not copying AutoMockable.stencil (when mocks are needed) — Sourcery generates nothing silently
- Importing a Kit with a plain `import`, which is public in Swift 6. Use `internal import`, or `public import` only where a public declaration uses its types. SwiftLint's `explicit_kit_import_access` rule rejects it.
- Not adding to Project.swift — package exists but isn't in the workspace
- Not giving the package a layer in `.dev/kit-dependencies.txt` — `./Scripts/check.sh` fails
- Not adding the package's `Sources` to `.swiftlint.yml` `included:` — the package compiles but is
  silently never linted, so violations pile up until someone notices the gap
