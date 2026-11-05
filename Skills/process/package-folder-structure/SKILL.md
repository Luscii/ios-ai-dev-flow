---
name: package-folder-structure
description: Use when organizing, reorganizing, or reviewing the folder structure of any *Kit package. Use when files are in the wrong location, when a package feels disorganized, when creating a new package's directory layout, when moving files between folders, or when someone asks "where should this file go?" Also use when you encounter Domain/ folders (should be Models/) or ServiceContainer.swift/Module files at root level (should be in Infrastructure/), when deciding between `public import` and `internal import` for a Kit, when deciding whether a declaration should be public, or when adding, removing, or changing a Kit dependency in a `Package.swift` or in a Kit test target in `Project.swift`.
---

# Package Folder Structure Convention

Every *Kit package follows a role-first folder convention so that any package can be opened and understood at a glance. Folders describe what files *do* (Services/, Models/, Features/), not what domain entity they belong to. A package repository (`./Scripts/config.sh packageAtRoot` prints `true`) has one package at its root, `Sources/<Package>/`, which follows the same convention.

When `.dev/skills/package-folder-structure.md` exists, read it too: the project's own additions to this skill, such as its Kits by kind and the layout of its special ones.

## Standard Folder Convention

```
{Package}/Sources/{Package}/
  Infrastructure/          # ServiceContainer.swift, {Package}Module.swift
  Features/                # SwiftUI views grouped by feature area
    {FeatureName}/         # e.g., List/, Details/, Editor/
  Services/                # Business logic services
    {ServiceGroup}/        # e.g., Persistence/, Validation/, Formatting/
  Models/                  # DTOs, model extensions, internal data structures
    {EntityOrGroup}/       # e.g., Extensions/, Drafts/
  Protocols/               # Cross-module protocol contracts (with no-op defaults)
  Navigation/              # Destination enums, sheet enums, content views
  SharedUI/                # Shared UI components used across features in this package
  Generated/               # Sourcery auto-generated mocks (never edit)
  Resources/               # Assets, plists, strings (only if needed)
```

Only create folders that the package actually needs — no empty placeholders.

## Key Rules

### Infrastructure/ is mandatory for DI files
`ServiceContainer.swift` and `{Package}Module.swift` always go in `Infrastructure/`. These are package plumbing, not features or services. If you see them at the root level, move them.

### Models/, not Domain/
Use `Models/` for DTOs, model extensions, and internal data structures. `Domain/` is too broad — services could arguably belong there too. If you encounter a `Domain/` folder, rename it to `Models/`.

### SharedUI/, not Components/
Shared UI pieces used across features within the same package go in `SharedUI/`. `Components/` is too generic and doesn't communicate scope. Exception: DesignKit uses `Components/` because it IS a component library.

### No catch-all folders
Every file must be categorized into a specific, meaningful folder. If a file doesn't fit anywhere, that's a signal to create an appropriately named folder — not to dump it at the root.

### Role-first, not entity-first
Organize by what files do, not what domain entity they relate to. So `Services/Formatting/` and `Models/Extensions/` — not `Items/Services/` and `Items/Models/`.

## Package Classification

### Flat Packages
Packages with no services or features (just models, utilities, or thin wrappers). Only change needed: move `ServiceContainer.swift` + `Module.swift` into `Infrastructure/` if they exist. Other files stay at root or in existing subdirectories.

Examples: ContainerKit, LocalizationKit, ConfigKit, FeatureFlagKit, AnalyticsKit, ErrorTrackerKit, TestSupportKit, ModelPreviewKit

### Structured Packages
Packages with services and/or features. Use the full convention above, creating only the folders that are needed.

Examples: ModelKit, BootstrapKit, and every feature Kit

### Special Cases

**ModelKit** uses role-first with entity subdirectories inside `Models/`:
```
Models/
  Common/          # Timestampable and shared extensions
  Schema/          # SwiftData schema versions and the migration plan
  <Entity>/        # One folder per entity group: its models + extensions
```

**BootstrapKit** has `Adapters/` for cross-module adapter implementations — classes that bridge protocols defined in lower-level packages (in their `Protocols/`) to concrete implementations in higher-level packages — once the first bridge lands (`dependency-injection` skill):
```
Infrastructure/    # ServiceContainer, BootstrapModule
Services/          # AppInitializer
Adapters/          # One adapter per bridge, named after what it bridges
```

**DesignKit** uses `Components/` + `Core/` instead of `Features/` + `Services/` — appropriate for a design system:
```
Infrastructure/    # ServiceContainer.swift, DesignModule.swift, when it has services
Components/        # All UI components by category: EmptyState/, FormFields/, …
Core/              # Design tokens: Animation/, Colors/, …
Resources/         # The color sets and other assets
```

## Moving Files

Use `git mv` to preserve history. SPM compiles all `.swift` files under `Sources/` regardless of subfolder, so moving files between subfolders never breaks imports or compilation. After moves:

1. `./Scripts/generate.sh` — regenerate workspace
2. `./Scripts/check.sh` — format + lint
3. `./Scripts/build.sh` — verify compilation

## Import Access Levels

A Kit's imports and public declarations decide what every client of the Kit sees. In Swift 6 a plain `import` is public, so an import's access level is part of the Kit's API.

- **A Kit imports another Kit with an explicit access level.** `internal import` by default; `public import` only in a file whose public declarations use that Kit's types. Never a plain `import <Kit>`. Why: a plain import is public, so it exposes the imported Kit even when nothing public uses it. SwiftLint's `explicit_kit_import_access` rule rejects it in `*Kit/Sources`. Apple frameworks keep plain imports.
- **A declaration is public only when another module uses it**: the Module facade, shared models, and the protocols other Kits implement or call. Everything else is internal. Why: each public declaration that uses another Kit's types forces a `public import`, which makes every client depend on that Kit.
- **A Kit's public API uses another Kit's types only for** ModelKit models, DesignKit types (and a shared formatting Kit's) in UI components, a shared navigation Kit's types, and bridge protocols. Anything else goes behind the Kit's own facade. Why: otherwise a client of one feature Kit ends up depending on another feature Kit it never imports.
- **No `@_exported import`.** Why: it hands every client the whole imported module.

Swift warns when no public declaration in a file uses its `public import` (`[#UnusedImportAccess]`), so a clean build means every `public import` is needed. Once one file in a module gives an import an explicit level, every file in that module must, or Swift reports "ambiguous implicit access level".

Generated mocks follow the same rules. The `AutoMockable.stencil` template is identical in every Kit, and each Kit's `.sourcery.yml` lists the modules its mocks import, by access level and matching the Kit's other files: `autoMockableImports` for `internal`, `autoMockablePublicImports` when a public protocol uses the module's types, and `autoMockablePlainImports` for a module the Kit imports plainly, such as SwiftData. The `adding-mocked-protocol` skill has the details.

## Kit Dependencies

Every Kit belongs to one of four layers, listed in the Kit layer rules, `.dev/kit-dependencies.txt` (the config's `kitDependencies` names the file). `./Scripts/kit-deps.sh`, run by `./Scripts/check.sh`, reads every `*Kit/Package.swift` (library and test targets) and the Kit test targets in `Project.swift`, and fails on a dependency these rules forbid. The app's targets (the app, its widgets, its apps on other platforms) are composition roots and aren't checked. A package repository has no Kits, so it has no layer rules.

| Layer | What goes there | Examples |
|-------|-----------------|----------|
| Composition | Wires the features together | BootstrapKit |
| Feature | One area of the app | a Kit per area, such as a settings Kit |
| Shared | Navigation, plus building blocks several features use | a navigation Kit, once two features link to each other |
| Foundation | Infrastructure, models, design, and platform services | ModelKit, DesignKit, LocalizationKit, ConfigKit |

- **Dependencies point down.** A Kit depends only on Kits in its own layer or below. Why: a lower Kit that reaches up drags a feature into every Kit that uses it.
- **Feature Kits never depend on each other.** A feature reaches another through a shared navigation Kit or a bridge protocol that BootstrapKit wires up (`dependency-injection` skill). Logic two features share moves down to Shared or Foundation. Why: features that depend on each other can't change or build apart.
- **Kits in the same Foundation, Shared, or Composition layer may depend on each other, with no cycles.** Why: SwiftPM rejects cycles between library targets, but not a test target that depends on a Kit depending back on the Kit under test, and that cycle breaks the package's standalone build.
- **There's no limit on how many Kits a Kit depends on.** Why: the layers decide which Kits are allowed, and most fan-out is the basic Foundation Kits.
- **Test targets follow the same rules as their library.** TestSupportKit is test-only: only test targets may depend on it. Why: a test that needs a Kit its library can't use crosses a boundary the code doesn't have.
- **Each third-party package has one wrapper Kit**, named by a `wrapper` line in the layer rules: an analytics SDK in AnalyticsKit, a crash reporter in ErrorTrackerKit, a remote flag service in FeatureFlagKit. Every other Kit uses the wrapper's facade and never imports the vendor's module, even though it's visible through the wrapper. Why: replacing or upgrading a vendor touches one Kit.
- **A target declares exactly the Kits it imports**, in `Package.swift` and in its `Project.swift` test target. Why: Xcode lets a target import a Kit it only gets through another dependency, which hides the dependency from these rules and breaks the package's standalone build. A declared Kit nothing imports makes the graph look bigger than it is.

A new Kit gets a `layer` line in the layer rules; the check fails on a Kit without one. When a dependency you need is forbidden, use a bridge protocol or move the shared code down a layer.

A known offender is an `exception` line in the same file, naming the ticket that removes it. The check fails on an exception that is no longer needed, so the PR that fixes an offender deletes its line. A new exception needs the developer's approval and a ticket to remove it.

## Where Should This File Go?

| File type | Folder |
|-----------|--------|
| ServiceContainer.swift | `Infrastructure/` |
| {Package}Module.swift | `Infrastructure/` |
| SwiftUI views for a feature | `Features/{FeatureName}/` |
| Business logic services | `Services/{Group}/` |
| DTOs, data transfer objects | `Models/` |
| Model extensions | `Models/{Entity}/` or `Models/Extensions/` |
| Draft/form models | `Models/Drafts/` |
| Cross-module protocol contracts (with no-op defaults) | `Protocols/` |
| Adapter implementations bridging protocols to concrete modules | `Adapters/` (BootstrapKit only) |
| Navigation destinations | `Navigation/` |
| Shared views across features | `SharedUI/` |
| Sourcery-generated mocks | `Generated/` (never edit) |
| Assets, plists, strings | `Resources/` |
