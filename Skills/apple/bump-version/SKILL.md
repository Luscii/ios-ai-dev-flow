---
name: bump-version
description: Change the app's marketing version (MARKETING_VERSION) wherever the project sets it, and regenerate a Tuist workspace. Use for "bump the version", "set the version to 1.12", or a new version for an App Store submission. The version's What's New text is release-notes'.
---

# Bump Marketing Version

The marketing version is the `MARKETING_VERSION` build setting.

- **Where it is**: where the project keeps its build settings, `Project.swift` under Tuist, or else the Xcode project's `project.pbxproj` or an `.xcconfig` file.
- **How often**: once in the shared settings, and once for each target that sets its own, such as the app, a widget or the app on another platform. Every occurrence stays identical.
- **Search before editing**, so a newly added target can't be missed:
  ```bash
  rg -n 'MARKETING_VERSION"? *[=:]' -g '*.swift' -g '*.pbxproj' -g '*.xcconfig'
  ```
- When `.dev/skills/bump-version.md` exists, read it too: the project's own additions to this skill, such as the file and the targets that carry the version, or how its build number is set.
- **The build number** (`CURRENT_PROJECT_VERSION`) follows the rule those notes give. Without one, leave it as it is, and ask the developer before changing it.

## Steps

1. Decide the new version: a new user-facing feature raises the minor, a fix-only release the patch. Confirm it with the developer when they didn't give it.
2. Edit every `MARKETING_VERSION` the search found. Leave the `$(MARKETING_VERSION)` references, such as `CFBundleShortVersionString`'s, as they are.
3. Under Tuist, regenerate the workspace, since `Project.swift` changed: `./Scripts/generate.sh`.
4. Name the change plainly, as the history does: "Bump marketing version to X.Y.Z".
5. Offer the natural follow-up: the new version's release notes (`release-notes` skill).

A version bump alone needs no schema change. When the release includes changes to the app's data model, check the project's own schema rules, in its skill for its models when it has one, for what the release requires of them.
