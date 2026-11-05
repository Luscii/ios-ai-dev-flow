---
name: dependency-injection
description: The project's dependency injection patterns — per-Kit ServiceContainer, Module facade, Registrable, cross-module adapters, constructor injection. Use when the developer says "wire it up", "register the service", "expose it from the module", "how do I inject this", "where does this service live", "Kit A needs something from Kit B", when adding any service to a container, when a service calls a Module or an `init` default builds a dependency, when code declares `static let shared` or static state, when a caseless enum or static function reads UserDefaults, files, `Bundle.main` or a system singleton like `UIApplication.shared`, or when tempted to use a singleton, @Injected, @Environment for services, or a DI framework.
---

# Dependency Injection

No DI framework, no `@Injected`, no service locators in business code. Everything is **constructor injection**, wired manually in each Kit's internal `ServiceContainer` and exposed via a public `*Module` facade. Both live in `Sources/<Kit>/Infrastructure/`. A package repository (`./Scripts/config.sh packageAtRoot` prints `true`) has one of each, for its one package.

When `.dev/skills/dependency-injection.md` exists, read it too: the project's own additions to this skill, such as its current bridges and the singletons its containers hold.

## ServiceContainer (internal)

One singleton per Kit: `final class ServiceContainer: Sendable { static let shared = ServiceContainer() }`. Pick the member kind by lifecycle:

| Pattern | When |
|---|---|
| `func foo() -> T` | New instance per call — the default for stateless services |
| `let foo: T` | True singleton (`modelContainer`, `errorTracker`) |
| `@MainActor lazy var` | Singleton that must be MainActor-isolated, such as a store the whole app observes |
| `@MainActor var` | Replaceable, MainActor (view-factory registrations) |
| `Registrable<T>` | Replaceable at any isolation, such as a bridge's adapter (see below) |

Sendability: no mutable state → plain `Sendable`; any `Registrable`/`@MainActor lazy var`/`@MainActor var` → `@unchecked Sendable` + `nonisolated init() {}`.

Factories compose dependencies inline — e.g. `func itemCreator() -> ItemCreating { ItemCreator(localDataStore: localDataStore()) }`. Cross-kit services are pulled through the other Kit's Module (`ModelModule.itemFinder`), never by constructing its internals.

## Module facade (public)

Public `enum <Feature>Module` with `static` properties/functions delegating to `ServiceContainer.shared`; view factories are `@MainActor static func` returning `some View` or `AnyView` (e.g. `ItemModule.itemDetailsView(for:)`). This is the **only** public surface — implementations and the container stay internal.

## Crossing packages without a dependency

When a lower-level Kit needs behavior owned by a higher-level one, define a protocol in the lower Kit with a no-op default; `BootstrapKit` implements the adapter and registers it in `AppInitializer.initialize()` (via `Registrable` or a settable var). Implementations live in `BootstrapKit/Sources/BootstrapKit/Adapters/`. Check `AppInitializer.initialize()` for the current set before inventing a new mechanism.

The mechanism: `ContainerKit`'s `Registrable<T>` holds the no-op default, the lower Kit exposes `register<Name>(_:)` on its Module, and `AppInitializer.initialize()` registers the adapter at launch, so what it registers is the current set of bridges.

Bridges that ship a no-op default keep the no-op only for tests and as the placeholder in the bridge's registration (a `Registrable` or a settable var) — `AppInitializer` must register the real adapter so production isn't silently left on the no-op.

## Where a dependency may come from

The container is the only place that builds a dependency or looks one up. Everything else receives it.

- **A service or store never calls a `*Module` or `ServiceContainer.shared`.** It takes every dependency through `init`. Why: a lookup hides the dependency from the container, so a test can't replace it or check what it received. Exception: an adapter whose whole job is to wrap another Kit's Module, like the files in `BootstrapKit/Sources/BootstrapKit/Adapters/`.
- **A `*Module` only delegates to its `ServiceContainer`.** It doesn't build implementations or hold logic. Why: whatever a Module builds sits outside the container, where nothing can inject it and no test can reach it.
- **An `init` never has a default that builds a real implementation.** Defaults may be system handles reached through `.standard`, `.current` or `.default` (`UserDefaults.standard`, `UNUserNotificationCenter.current()`), clocks and `Date.init` closures, or plain values. A system object that has to be built, like `EKEventStore()` or `HKHealthStore()`, is built in the container. Why: a default picks its own sub-dependencies, which can quietly differ from the container's wiring, and the container no longer shows that the dependency exists.
- **A no-op default (a `NoOp…` implementation of the protocol) is only a convenience for tests.** The container passes the real dependency explicitly; outside tests, a no-op only appears as the placeholder in a bridge's registration (a `Registrable` or a settable var) until `AppInitializer` registers the real adapter. Why: production code that falls back on a no-op silently drops work, like uploads that never get scheduled.

These patterns look similar but are allowed; don't flag them:

- A view reads a stateless formatter or converter from another Kit's Module (a `FormattingModule.amountFormatter`, say).
- A view builds its `@State` store in `init` from services the container injected.
- A view's `init` defaults a parameter to `ServiceContainer.shared.x()` of its own Kit. The container still builds the service.
- Types the system creates, which can't take constructor injection: widget timeline providers, and App Intents (through `IntentDependencies`).
- An app target on another platform that has no Kit or container of its own, such as a Watch app.

## Singletons and static code

The container is also the only place that holds a singleton, and static code stays pure. SwiftLint enforces what a regex can catch: `singleton_outside_container` and `system_singleton_outside_container` in `.swiftlint.yml`, and `service_container_in_tests` in `.swiftlint-tests.yml`. The singleton rules exclude only `ServiceContainer.swift`, and no file is ever added to their `excluded` lists.

- **Only a Kit's `ServiceContainer` holds a singleton.** Make it a `let` or `@MainActor lazy var` there (see the table above) and inject it. No other type declares `static let shared` or keeps mutable static state, a static cache included. Why: a static singleton is reachable from anywhere, so nothing shows who depends on it, and tests share its state.
- **Static code only works on what it's passed.** A caseless enum or static function that reaches `UserDefaults.standard`, the file system or the App Group container, `Bundle.main`, a system singleton, a `*Module`, or static state is a service: give it a protocol, an implementation and a container entry (`adding-service` skill). Pure helpers, mappers, and functions that get their `ModelContext`, URL or `UserDefaults` as a parameter stay static. Why: callers can't replace what a static reaches, so their tests touch real storage.
- **A service gets system singletons through `init`, and the container passes them.** That covers `UserDefaults.standard`, `CKContainer.default()`, `UIApplication.shared`, `URLSession.shared`, `URLCache.shared` and `WidgetCenter.shared`. An `init` default of `.standard` or `.default()` is fine, as the rule above says. So does an adapter whose whole job is to wrap one of these APIs behind a protocol, with the singleton as its `init` default. Why: the container shows the dependency, and a test can replace it.

These are allowed; don't flag them:

- A helper that only the container or `AppInitializer` calls to build the container.
- A store's private `nonisolated static` helper that does the store's work off the main actor, using only what the store was given.

## Rules of thumb

- Views get services from their own Kit's `ServiceContainer` at construction (or via the Module factory), not from other Kits' Modules — the stateless formatters above are the one exception.
- Tests **never** touch a ServiceContainer — construct the SUT directly with mocks (`adding-mocked-protocol` skill).
- Services are nonisolated; `@MainActor` only for `@Observable` UI stores, protocols that control a `@MainActor` system such as sync, and coordinators that exclusively drive a `@MainActor` dependency. A mixed type (mostly nonisolated work + one main-actor-bound value a view reads) should be **split** — thin main-actor surface for that value, nonisolated worker for the rest — not blanket-`@MainActor`.
- `ModelContext` is injected as a parameter into composable services; an entry-point service that runs on its own, such as a seeder, creates its own from the injected `ModelContainer`.
- New Kit? `adding-kit-package` skill scaffolds the container + module.
