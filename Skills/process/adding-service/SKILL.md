---
name: adding-service
description: Add a new service to an existing Kit following the project's protocol-first pattern (Creator/Finder/Updater/Deleter naming, AutoMockable, constructor injection). Use when the developer says "add a service", "we need something that creates/finds/updates/deletes X", "extract this logic out of the view", "add business logic for X", or any new protocol + implementation in a *Kit package.
---

# Adding a Service

Services follow a strict protocol-first pattern with constructor injection and mock generation.

When `.dev/skills/adding-service.md` exists, read it too: the project's own additions to this skill, such as the rules a service that mutates synced models follows, and its test containers.

## Steps

Replace `Foo` with the service domain and `BarKit` with the target package. In a package repository (`./Scripts/config.sh packageAtRoot` prints `true`), the paths below start at `Sources/<Package>/` and `Tests/<Package>Tests/`, and step 3's Module is the package's own.

### 1. Create protocol + implementation

File: `BarKit/Sources/BarKit/Services/<Category>/FooService.swift`

Categories: the role of the service, such as `Operations/`, `Persistence/`, `Validation/`, `Filters/`, `Conversion/`, `Formatting/` or `Lifecycle/`. Use the Kit's existing ones first.

```swift
import SwiftData
internal import ModelKit

// sourcery: AutoMockable
/// One plain-language sentence: what this service does for the caller.
protocol FooProviding {
  func doSomething(for item: Foo, using context: ModelContext) throws
}

final class FooService: FooProviding {
  private let localDataStore: DataStoring

  init(localDataStore: DataStoring) {
    self.localDataStore = localDataStore
  }

  func doSomething(for item: Foo, using context: ModelContext) throws {
    // Brief WHY-comment when the body has non-obvious logic, an invariant, or a
    // sync/transaction subtlety. Skip it for trivial pass-throughs.
    try localDataStore.update(item, in: context, saveImmediately: true) {
      // mutate model properties
    }
  }
}
```

A service with no SwiftData behind it takes and returns plain values and imports only what it uses.

Critical conventions:
- Two naming patterns:
  - **CRUD services**: `FooCreator`/`FooCreating`, `FooDeleter`/`FooDeleting`, `FooUpdater`/`FooUpdating`, `FooPinToggler`/`FooPinToggling`
  - **Non-CRUD services**: `FooService`/`FooProviding`
- CRUD services that create or update use DTOs: `FooCreateData`, `FooUpdateData`
- `// sourcery: AutoMockable` annotation above the protocol
- **Doc comment** every service protocol: a single concise `///` line (plain words, what it does) placed directly above the protocol — i.e. *below* the `// sourcery:` annotation, which keeps Sourcery happy. Add a short `///` on an individual method only when it is genuinely non-obvious.
- **Comment the implementation** where the WHY isn't obvious — invariants, sync/transaction subtleties (e.g. capture cloud IDs before delete, emit tombstones only after the transaction commits), or surprising logic. Keep comments short; never restate what well-named code already says, and skip trivial one-line pass-throughs.
- **Synced mutations follow the project's sync rules** — when the project's models sync, a service that commits a create, update or delete does what its notes say after the save succeeds, such as prompting an upload, only when it owns the save. Composable services that defer saving leave it to their caller.
- Services are **nonisolated** by default — do NOT reach for `@MainActor` reflexively. It IS warranted when the type *is* UI state (an `@Observable` store), passes non-Sendable SwiftData values (`@Model`, `ModelContext`, drafts) through an `async` method (they can't cross an actor boundary), calls a `@MainActor` dependency *synchronously* (e.g. a `@MainActor` Module static), or only orchestrates `@MainActor` deps (e.g. drives a sync controller). It is NOT warranted on a plain synchronous service — that already runs on main when a view calls it, so the annotation only adds a constraint. If a worker exposes one small main-actor-bound value a view reads, **split it** (nonisolated worker + thin main-actor surface) rather than pinning the whole type. When unsure, drop `@MainActor` and let the compiler decide: builds clean under strict concurrency → it was nonisolated; demands `@unchecked Sendable` or async-ifying a sync call → keep it.
- `final class` for the implementation with constructor injection for all dependencies
- `ModelContext` passed explicitly as parameter for composable services; heavy entry-point services create their own via `ModelContext(container)`
- Services rethrow errors — no wrapping or custom error handling layer

### 2. Register in ServiceContainer.swift

The container wires dependencies via constructor arguments using plain factory methods:

```swift
func fooService() -> FooProviding {
  FooService(localDataStore: localDataStore())
}
```

For cross-module dependencies, use Module enums:

```swift
func localDataStore() -> DataStoring {
  ModelModule.localDataStore
}
```

### 3. Expose via Module facade (if needed by other packages)

```swift
public enum BarModule {
  public static var fooService: FooProviding {
    ServiceContainer.shared.fooService()
  }
}
```

### 4. Check .sourcery.yml args

If the protocol references types from other modules (e.g., `ModelContext`, `Item`), the `.sourcery.yml` must declare those imports. `ModelContext` comes from SwiftData, which the Kit's other files import plainly; `Item` comes from ModelKit, imported `internal`:

```yaml
args:
  autoMockablePlainImports: [SwiftData]
  autoMockableImports: [ModelKit]
```

Without this, the generated mock won't compile because it can't find the types. Use `autoMockablePublicImports` instead of `autoMockableImports` when the protocol is public; see the `adding-mocked-protocol` skill.

### 5. Run Sourcery

```bash
./Scripts/sourcery.sh
```

Verify the mock was generated in `BarKit/Sources/BarKit/Generated/AutoMockable.generated.swift`.

### 6. Write tests

File: `BarKit/Tests/BarKitTests/Services/FooServiceTests.swift`

Follow the **`adding-mocked-protocol` skill** — it owns the full test-class setup, the generated mock API (property naming, `CallsCount`/`ReceivedArguments`/`ReturnValue`/`ThrowableError`), and verification patterns. In short: `createSUT()` instantiates the implementation directly with real defaults and tests override specific deps with mocks; `TestModelContainer.fullSchema()`, or a narrower container TestSupportKit offers, for in-memory SwiftData; no `@MainActor` on service test classes; backtick-quoted human-readable test names (e.g. `` func `Does something for valid item`() ``).

### 7. Verify

```bash
./Scripts/sourcery.sh   # Regenerate mocks
./Scripts/build.sh      # Compile
./Scripts/test.sh       # Run tests
```

## Error Handling

Services rethrow errors — there is no custom ErrorHandler layer. If a service needs to undo state on failure, use a do/catch with rethrow:

```swift
func togglePin(_ foo: Foo, using context: ModelContext) throws {
  let wasPinned = foo.isPinned
  do {
    try localDataStore.update(foo, in: context, saveImmediately: true) {
      $0.isPinned.toggle()
    }
  } catch {
    foo.isPinned = wasPinned  // rollback
    throw error
  }
}
```

For error tracking, `ErrorTracker` (from `ErrorTrackerKit`) is registered at the app level via `BootstrapKit` — individual services don't interact with it directly.

## Common Mistakes

- Missing `// sourcery: AutoMockable` — no mock generated, tests can't inject
- Protocol without `-ing` suffix — breaks naming convention
- Adding `@MainActor` to a service protocol or implementation — services are nonisolated (only exceptions: the type is an `@Observable` UI store, or it solely drives `@MainActor` deps like a sync controller)
- Blanket-pinning a worker with `@MainActor` because it exposes one main-actor-bound value a view reads — split it instead (nonisolated worker + thin main-actor surface)
- Missing constructor parameter for a dependency — all dependencies must be injected via init
- Forgetting to wire the dependency in `ServiceContainer` — the container must pass constructor arguments
- Forgetting to run `./Scripts/sourcery.sh` after adding protocol
- Missing `.sourcery.yml` args for external types — mock won't compile
- Using `@Environment(\.modelContext)` in services — ModelContext must be passed as parameter
- Registering cross-module deps directly instead of through Module enum
