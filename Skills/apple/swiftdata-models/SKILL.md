---
name: swiftdata-models
description: Tepuy-specific SwiftData rules — CloudKit-safe @Model constraints, schema versioning/migration convention, LocalDataStore mutation rules, model file placement. Use when the user says "add a field/property to X", "store/persist/save Y", "new model/entity", "add a relationship", "we need a migration", "track Z per workout", or any change touching a @Model, schema version, or index.
---

# SwiftData Models (Tepuy Rules)

Models live in `ModelKit/Sources/ModelKit/Models/<Domain>/` (Sessions, WorkoutTemplates, Goals, …). Schema versioning lives in `Models/Schema/`. These project invariants **override** generic SwiftData advice.

## CloudKit-safe `@Model` constraints (every model, no exceptions)

- **No `@Attribute(.unique)`** — CloudKit doesn't support it.
- Every property has a **default value or is Optional**; every relationship is **Optional with `.nullify`** delete rule.
- **Never `#Index` an enum property** — compiles, then crashes at `ModelContainer` init.
- New non-optional enum fields are a trap even without `#Index`: inferred lightweight migration does **not** apply the default, the column materializes as nil, and the generated getter force-casts nil → crash on first post-upgrade launch. Store as **Optional + coalescing accessor** (`activityType` + `activityTypeUnwrapped` on `WorkoutSession` is the reference pattern).

## Schema versioning & migration

Current schema is defined in `Models/Schema/` (`Schema_X_Y_Z.swift` + `TepuyMigrationPlan.swift`). Convention:

- **Live models never carry a version suffix** — `WorkoutSession.swift` is always the current schema.
- When a real migration is needed: (1) snapshot the **old** models as frozen versioned copies (`WorkoutSession_1_2_0.swift`) referenced only by the old `Schema_1_2_0`; (2) create the new `Schema_X_Y_Z` pointing at the live models; (3) add a `MigrationStage` in `TepuyMigrationPlan`. Old schemas are self-contained snapshots — never have a new schema borrow an old schema's model list.
- **Additive optional fields need no new schema version** — inferred lightweight migration handles them.
- **A new synced field needs a CloudKit deploy before its release.** Production has a deployed CloudKit schema, which only takes additions and never gains a field on its own, so a release whose records carry a new field can't sync them until the field is deployed to production in the CloudKit Console. Give the release a task for the deploy. Fill the Development schema from a Prod-Debug build (the "Tepuy Prod" scheme), not a Dev one: Dev builds sync to the separate `iCloud.com.hatilustudio.tepuy.dev` container.

## Mutation & sync rules

The `sync` skill owns the sync invariants (every `ModelContext` call through `DataStoring`, every `DataStoring` call in a service, mutate via `LocalDataStore.update`, tombstones after commit, transactions, cascade roots, reconcile-by-id); `Docs/CloudKitSync.md` contains the full architecture and rationale. Read both before changing persistence behavior for a syncable model.

## Model liveness

A sync merge can delete a row out from under a held `@Model`; reading **any** persistent property on it (relationship, attribute, even the `id` attribute) is a fatal "backing data could no longer be found" crash. The toolkit is `Array+Live.swift`: `isLive`, `Optional.live`, `Array.liveModels`, `Array.liveFirst`, `liveIdentified`/`liveIndexed`, and per-relationship `liveX` / `xUnwrapped` accessors (each self-guards `self.isLive` before reading the raw relationship). Apply these rules:

- **Read relationships live** — to-one via `liveX` (not raw `.x`), to-many via `xUnwrapped`.
- **When you add a to-one relationship, add its `liveX` accessor** (and `xUnwrapped` if to-many) next to it, **and** add the relationship name to the shared alternation in the four relationship `prefer_live_*` rules in `.swiftlint.yml` (accessor / binding / higher_order / return) — keep it identical across all four, or new raw reads won't be linted (silent false-green). The header comment there lists the canonical name set.
- **A new singleton-ish model read from `@Query`** (like `Settings`) is read `query.liveFirst?.attribute ?? default` — a `@Query` array can still hold a row a merge invalidated. A store fetch can't: `localDataStore.fetch(_:in:)` returns only live rows, so a service reads what it fetches without filtering again. Filter any other array of models with `.liveModels`, the one spelling (`prefer_live_models` flags `.filter(\.isLive)`).
- **Use `persistentModelID` for framework identity across invalidation.** Never read a held model's `id` attribute merely to identify it after an async gap; carry its `UUID` before the gap or re-resolve it first.

A held model crossing an async UI gap (alerts, sheets, `onDisappear`, `init` `@State` seeds, editor stores) must be `isLive`/`.live`-guarded at the view/store boundary — not inside the deleter/updater, which assumes valid input.

## Plumbing

- `ModelContext` is not thread-safe — background work creates its own `ModelContext(container)`.
- Views read via `@Query`; services receive a context or create one — never pass a view's context to a detached task.
- `LocalDataStore.update` requires the `context` you pass to be the model's **own** context: it guards `model.modelContext === context` and throws `DataStoreError.wrongContext` otherwise (and `.notFound` if the model is detached). Don't hand it a fresh background context for a model fetched elsewhere — refetch the model in that context first.
- Tests: in-memory container via `TestModelContainer.fullSchema()` (TestSupportKit).
- After adding a model: register it in the current `Schema_X_Y_Z.models`, add seeding/sync support if user data (see `sync` skill "adding a syncable model").
