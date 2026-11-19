---
name: bump-version
description: Change the app's marketing version (MARKETING_VERSION) wherever the project sets it, and regenerate a Tuist workspace. Use for "bump the version", "set the version to 1.12", or a new version for an App Store submission.
---

# Bump Marketing Version

The marketing version is the `MARKETING_VERSION` build setting, where the project keeps its build settings: `Project.swift` under Tuist, or else the Xcode project's `project.pbxproj` or an `.xcconfig` file. It's set **once in the shared settings and once for each target that sets its own**, such as the app, a widget or the app on another platform, and every occurrence stays identical: search before editing, so a newly added target can't be missed.

```bash
rg -n 'MARKETING_VERSION"? *[=:]' -g '*.swift' -g '*.pbxproj' -g '*.xcconfig'
```

When `.dev/skills/bump-version.md` exists, read it too: the project's own additions to this skill, such as the file and the targets that carry the version, or how its build number is set. The build number (`CURRENT_PROJECT_VERSION`) follows the rule those notes give: without one, leave it as it is, and ask the developer before changing it.

1. Decide the new version: a new user-facing feature raises the minor, a fix-only release the patch. Confirm it with the developer when they didn't give it.
2. Edit every `MARKETING_VERSION` the search found, and leave the `$(MARKETING_VERSION)` references, such as `CFBundleShortVersionString`'s, as they are.
3. Under Tuist, regenerate the workspace, since `Project.swift` changed: `./Scripts/dev generate`.
4. Offer the natural follow-up: the new version's release notes (`release-notes` skill, in the folder its project's notes name).

- A version bump alone needs no schema or sync change, but when the release includes SwiftData model changes, check the project's schema rules (its `swiftdata-models` skill, when it has one) for whether a schema version snapshot is required.
- Name the change plainly, as the history does: "Bump marketing version to X.Y.Z".
