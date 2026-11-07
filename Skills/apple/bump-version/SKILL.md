---
name: bump-version
description: Bump the app's marketing version, the MARKETING_VERSION build setting, wherever the project sets it (Project.swift under Tuist), and regenerate a Tuist workspace. Use when the developer says "bump the version", "raise it to 1.12", "set the version for the release", "prepare a new release", "time to ship a new version", or anything about changing the app version for an App Store submission.
---

# Bump Marketing Version

The marketing version is the `MARKETING_VERSION` build setting, set where the project keeps its build settings: `Project.swift` under Tuist, or else the Xcode project's `project.pbxproj` or an `.xcconfig` file, **once in the project's shared settings and once for each target that sets its own**, such as the app, a widget, or the app on another platform. Every occurrence must stay identical—search before editing so a newly added target cannot be missed:

```bash
rg -n 'MARKETING_VERSION"? *[=:]' -g '*.swift' -g '*.pbxproj' -g '*.xcconfig'
```

The build number (`CURRENT_PROJECT_VERSION`) follows the project's own rule, which `.dev/skills/bump-version.md` gives. When it gives none, leave the build number as it is and ask the developer before changing it.

When `.dev/skills/bump-version.md` exists, read it too: the project's own additions to this skill, such as the file and the targets that carry the version, or how its build number is set.

## Steps

1. Decide the new version (semver-ish: new user-facing feature → minor, fix-only release → patch). Confirm with the developer if not specified.
2. Edit every `MARKETING_VERSION` the search found to the new value; leave the `$(MARKETING_VERSION)` references, such as `CFBundleShortVersionString`'s, as they are.
3. Under Tuist, regenerate the workspace, since `Project.swift` changed: `./Scripts/generate.sh`.
4. Offer the natural follow-up: release notes for the new version (see `release-notes` skill, `Docs/AppStore/ReleaseNotes/<version>/`).

## Watch out

- A version bump alone needs no schema/sync changes — but if the release includes SwiftData model changes, check the project's schema rules (its `swiftdata-models` skill, when it has one) for whether a schema version snapshot is required.
- Commit message convention from history: `Bump marketing version to X.Y.Z` style, plain and factual.
