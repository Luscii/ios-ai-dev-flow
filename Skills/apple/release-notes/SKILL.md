---
name: release-notes
description: Draft the App Store's What's New files for a version in every store locale. Use when the developer asks to write or translate release notes. Files only, nothing uploaded.
---

# App Store Release Notes

This skill writes files only: uploading them goes through the project's own skill for it, when it has one.

When `.dev/skills/release-notes.md` exists, read it first: the project's own additions to this skill, such as its store locales, its sign-off, and where its product framing lives.

The notes are `<folder>/<version>/<locale>.txt`, one file per store locale, in the folder `.dev/skills/release-notes.md` names: the locales are the files of the latest version's folder, unless the project's notes say otherwise. When the notes name no folder, ask the developer for it, and for a first version for the store locales too, and write them in `.dev/skills/release-notes.md`. A locale the store fills from another, as English (U.K.) can from `en`, has no file of its own.

1. **Gather what shipped**: `git log --oneline <last-release-tag-or-version-commit>..HEAD`, and the specs in the vault folder (`./Scripts/dev config vault`) when a feature needs product framing. Confirm the version against the `MARKETING_VERSION` build setting, where the `bump-version` skill finds it.
2. **Select** 2–4 user-visible themes, the biggest feature first. Refactors, sync plumbing and tooling are invisible to users: fold them into "fixes and polish", or leave them out.
3. **Write English first**, in the voice of the latest version's `en.txt`: short prose paragraphs, one per theme and about three in all, with **no bullet lists, headings or emoji**, well under the App Store's 4000 characters. Speak to the user ("You can now…"), benefit first, then where to find it ("Turn it on in Settings"), and close with the sign-off the previous version used, such as a "plus fixes and polish" line and a thank-you.
4. **Translate natively**, not word for word, in the register the app's strings use and each locale's typography, such as French spaced punctuation, as the project's localization skill says when it has one. UI names, such as tab names and settings paths, match the app's localized strings: grep its `.strings` or `.xcstrings` files, and never invent a translation for a screen's name. Keep the sign-off equivalent but idiomatic, as the previous version's files have it.
5. **Read each file back once** for tone, against the previous version's register.
