---
name: swiftdata-models
description: The project's SwiftData rules — CloudKit-safe @Model constraints, schema versioning/migration convention, LocalDataStore mutation rules, model file placement. Use when the developer says "add a field/property to X", "store/persist/save Y", "new model/entity", "add a relationship", "we need a migration", "track Z per item", or any change touching a @Model, schema version, or index.
---

# SwiftData Models (Project Rules)

Models live in `ModelKit/Sources/ModelKit/Models/<Domain>/`, one folder per domain entity group. Schema versioning lives in `Models/Schema/`. These project invariants **override** generic SwiftData advice. A schema change is a risk `flow.sh` detects: it gets its own PR, and only after the developer approves the model design.

When `.dev/skills/swiftdata-models.md` exists, read it first: the project's own additions to these rules, such as how its models sync, the accessors that read a model safely after a sync merge, and its reference models.

## CloudKit-safe `@Model` constraints (every model, no exceptions)

These hold whether the store syncs with CloudKit today or is local (`cloudKitDatabase: .none`): they keep every model ready for sync, which is cheap now and a migration later.

- **No `@Attribute(.unique)`** — CloudKit doesn't support it. Enforce uniqueness in the creating service.
- Every property has a **default value or is Optional**; every relationship is **Optional with `.nullify`** delete rule, and the owning side cascades through its service, not the schema.
- **Never `#Index` an enum property** — compiles, then crashes at `ModelContainer` init.
- New non-optional enum fields are a trap even without `#Index`: inferred lightweight migration does **not** apply the default, the column materializes as nil, and the generated getter force-casts nil → crash on first post-upgrade launch. Store as **Optional + coalescing accessor** (`kind` + `kindUnwrapped`).
- Models that record when they were created and changed adopt `Timestampable`; `LocalDataStore` sets both dates.

## Schema versioning & migration

The current schema is defined in `Models/Schema/`: the schema versions (`Schema_X_Y_Z.swift` or `SchemaVN.swift`, as the project names them) and `<name>MigrationPlan.swift`, named after the app (`./Scripts/config.sh name`). Convention:

- **Live models never carry a version suffix** — `Item.swift` is always the current schema. Register each new model in the current schema's `models` list.
- **Additive changes need no new schema version** — a new model, or a new optional property with a default, is an inferred lightweight migration.
- When a change isn't additive (a rename, a type change, a non-optional property): (1) snapshot the **old** models as frozen versioned copies (`Item_1_2_0.swift`) referenced only by the old schema; (2) create the new schema version pointing at the live models; (3) add a `MigrationStage` in the migration plan. Old schemas are self-contained snapshots — never have a new schema borrow an old schema's model list.
- **When the store syncs with CloudKit, a new synced field needs a CloudKit deploy before its release.** Production has a deployed CloudKit schema, which only takes additions and never gains a field on its own, so a release whose records carry a new field can't sync them until the field is deployed to production in the CloudKit Console. Give the release a task for the deploy. Fill the Development schema from a Prod-Debug build (the `<name> Prod` scheme), not a Dev one: Dev builds sync to their own container (`iCloud.<bundleID>.dev`).

## Mutation rules

- Every `ModelContext` call goes through `DataStoring` (`LocalDataStore`): `insert`, `update`, `delete`, `fetch`, `fetchCount` and `transaction` take the context. The `model_context_outside_data_store` lint rule enforces it; when the store lacks a call you need, add it there.
- Only services call `DataStoring` (the `data_store_outside_services` lint rule): a view, store or widget reads through a Kit's finders and mutates through its creators, updaters and deleters (`adding-service` skill).
- Mutate through `LocalDataStore.update(_:in:saveImmediately:_:)`, which stamps `updatedAt` on a `Timestampable` model and saves.
- Work that must be atomic runs in `transaction(using:)`, with `saveImmediately: false` inside; the transaction commits once at the end and rolls back on a throw.
- A project whose models sync keeps its sync invariants in its own skill and docs, which its notes name. Read them before changing persistence behavior for a syncable model.

## Plumbing

- `ModelContext` is not thread-safe — background work creates its own `ModelContext(container)`.
- Views read via `@Query`; services receive a context or create one — never pass a view's context to a detached task.
- `LocalDataStore.update` requires the `context` you pass to be the model's **own** context: it guards `model.modelContext === context` and throws `DataStoreError.wrongContext` otherwise (and `.notFound` if the model is detached). Don't hand it a fresh background context for a model fetched elsewhere — refetch the model in that context first.
- Tests: an in-memory container via `TestModelContainer.fullSchema()` (TestSupportKit). ModelKit's own tests can't depend on TestSupportKit, which depends on ModelKit, so they build the container inline.
- After adding a model: register it in the current schema's `models`, add its sample rows to ModelPreviewKit's `SampleData` when a preview needs them, give it a finder before any view reads it, and add what the project's notes ask of a model that holds user data, such as its seeding and sync.
