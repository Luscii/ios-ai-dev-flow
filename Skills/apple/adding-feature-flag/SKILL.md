---
name: adding-feature-flag
description: Hide unfinished user-facing work behind a local DevelopmentFlag, test the gate in both states, turn it on while developing, and delete it at launch. Use when the developer says "put it behind a flag", "hide this until it's ready", "this feature will take several PRs", "launch X", "turn on the X flag", "remove the flag", or when a user-facing change spans more than one PR or shouldn't ship in the next release.
---

# Adding a Feature Flag

The rules behind this skill are in `Docs/development-process.md`.

When `.dev/skills/adding-feature-flag.md` exists, read it too: the project's own additions to this skill, such as where its developer tools are, or its remote flags.

## When a flag is required

- **Required**: a user-facing change spans more than one PR, or a finished change shouldn't ship in the next release.
- **Not needed**: bug fixes, refactors, and code the UI can't reach yet (new services, views nothing presents).
- **Can't be flagged**: SwiftData schema changes ship with the next release regardless. They get their own PR and the developer's approval of the model design (`swiftdata-models` skill).

## What a development flag is

`DevelopmentFlag` lives in FeatureFlagKit. It is local and synchronous: `isEnabled(_:)` reads an override that only Dev builds honor, those whose bundle id ends with `.dev` (`<bundleID>.dev`, with the Prod id from `./Scripts/config.sh bundleID`). Prod builds always read every development flag as off, even with an override set. Its default is off in every build, and launching the feature deletes it.

A remote flag service, when the app has one (the project's notes name it), is a separate mechanism in the same Kit: remote rollouts and kill switches, read over the network and long-lived. It never hides unfinished work. Never use it or `#if DEBUG` to hide unfinished work.

`./Scripts/run.sh --flag <name>` (repeatable) switches a flag on: it passes the flag in the variable the app reads at launch (`<prefix>_DEVELOPMENT_FLAGS`, with the config's `environmentPrefix`), and the app persists it, so the flag stays on across relaunches until it's switched off or the app is reinstalled. `run.sh` reinstalls the app on the simulator, so every run starts with all flags off. An app with developer tools also has a switch for each flag there, reading its `title` and `note`.

## Adding one

1. Add a case to `DevelopmentFlag`, with a doc comment naming the feature and the ticket note. Give it a `title` and a `note` saying what it shows, for its switch in developer tools. While no feature is behind a flag, the enum's only case is a placeholder that gates nothing, such as `dummy`: the new case replaces it.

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
5. Verify it in the simulator with `./Scripts/run.sh --flag <name>`, on the Mac with `./Scripts/run.sh --mac --flag <name>` when the app ships there, or switch it on in the app's developer tools. Check both flag states.

## Launching

Shipping the feature is its own small PR titled "Launch \<feature\>":

1. Delete the `DevelopmentFlag` case. If it was the last one, put the placeholder back in its place: Swift rejects an enum with a raw value and no cases, and with an empty enum every function that takes a flag warns that it never runs, which the zero-warning build rejects.
2. Delete every gate's off path, so the entry point is always shown.
3. Delete the off-state gate tests, and drop the flag from the on-state ones.
4. Search the repo for the flag's name. Nothing should remain.

Deleted lines don't count toward the PR size limit, so a launch PR is always small.
