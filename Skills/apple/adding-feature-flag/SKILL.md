---
name: adding-feature-flag
description: Hide unfinished user-facing work behind a local DevelopmentFlag, test the gate in both states, turn it on while developing, and delete it at launch. Use when the user says "put it behind a flag", "hide this until it's ready", "this feature will take several PRs", "launch X", "turn on the X flag", "remove the flag", or when a user-facing change spans more than one PR or shouldn't ship in the next release.
---

# Adding a Feature Flag

The rules behind this skill are in `Docs/development-process.md`.

## When a flag is required

- **Required**: a user-facing change spans more than one PR, or a finished change shouldn't ship in the next release.
- **Not needed**: bug fixes, refactors, and code the UI can't reach yet (new services, views nothing presents).
- **Can't be flagged**: SwiftData schema changes ship with the next release regardless. They get their own PR and the user's approval of the model design (`swiftdata-models` skill).

## What a development flag is

`DevelopmentFlag` lives in FeatureFlagKit, next to the Flagsmith flags, and is a separate mechanism from them:

| | `DevelopmentFlag` | Flagsmith (`BooleanFeatureFlag`, ...) |
|---|---|---|
| Purpose | Hide unfinished work on `main` | Remote rollout and kill switches |
| Read | Synchronous, `isEnabled(_:)` | Async, over the network |
| Default | Off in every build | Whatever the dashboard says |
| Override | Dev builds only: developer tools or `./Scripts/run.sh --flag <name>` | Flagsmith dashboard |
| Lifetime | Deleted at launch | Long-lived |

Prod builds (bundle ID `com.hatilustudio.tepuy`) always read every development flag as off, even through developer tools. Never use Flagsmith or `#if DEBUG` to hide unfinished work.

## Adding one

1. Add a case to `DevelopmentFlag`, with a doc comment naming the feature and the ticket note. Give it a `title` and a `note` saying what it shows, for its switch in developer tools. While no feature is behind a flag, its only case is `dummy`, which gates nothing: the new case replaces it.

   ```swift
   /// <What the feature is>. Ticket: <feature-slug>-01-<slug>
   case myFeature

   var title: String {
     switch self {
     case .myFeature: "My Feature"
     }
   }

   var note: String {
     switch self {
     case .myFeature: "<What switching it on shows>."
     }
   }
   ```

2. Gate the **entry points** only, meaning the places where a user reaches the feature (a tab, a row, a button, a menu item, a navigation destination). The views behind the entry point don't check the flag.
3. Inject `DevelopmentFlags` (`FeatureFlagModule.developmentFlags`) through the constructor of the type that decides whether the entry point shows, per the `dependency-injection` skill. No global or static reads in feature code.
4. Test the gate both ways, using the generated `DevelopmentFlagsMock`: with the flag off the entry point is hidden, and with it on the entry point is reachable. The feature's own tests run with the flag on.
5. Verify it in the simulator with `./Scripts/run.sh --flag <name>` (the flag is repeatable), or switch it on in developer tools (Settings → Data management, Developer Tools section). A flag passed with `--flag` stays on across relaunches until it's switched off in developer tools. `run.sh` reinstalls the app on the simulator, so every run starts with all flags off.

## Launching

Shipping the feature is its own small PR titled "Launch \<feature\>":

1. Delete the `DevelopmentFlag` case. If it was the last one, put `dummy` back in its place: Swift rejects an enum with a raw value and no cases, and with an empty enum every function that takes a flag warns that it never runs.
2. Delete every gate's off path, so the entry point is always shown.
3. Delete the off-state gate tests, and drop the flag from the on-state ones.
4. Search the repo for the flag's name. Nothing should remain.

Deleted lines don't count toward the PR size limit, so a launch PR is always small.
