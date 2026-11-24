---
name: release-notes
description: Draft the App Store's What's New files for a version in every store locale. Use when the developer asks to write or translate release notes, as in "write the release notes", "what's new for 1.12", "translate the release notes". Files only, nothing uploaded. Setting the version itself is bump-version's.
---

# App Store Release Notes

This skill writes files only. Uploading them goes through the project's own skill for it, when it has one.

When `.dev/skills/release-notes.md` exists, read it first: the project's own additions to this skill, such as its store locales, its sign-off, and where its product framing lives.

## The files

- **Where**: `Docs/AppStore/ReleaseNotes/<version>/<locale>.txt`, one file per store locale. That folder is the default: when `.dev/skills/release-notes.md` exists and names another, write them there.
- **Which locales**: the files of the latest version's folder, unless the project's notes say otherwise.
- **For a first version**, ask the developer for the store locales, and write them in `.dev/skills/release-notes.md`.
- A locale the store fills from another, as English (U.K.) can from `en`, has no file of its own.

## Steps

1. **Gather what shipped**: `git log --oneline <previous release>..HEAD`, from the previous release's tag, or without one from the commit that set its version.
   - Read the specs in the vault folder (`./Scripts/config.sh vault`) when a feature needs product framing.
   - Confirm the version against the `MARKETING_VERSION` build setting, where the `bump-version` skill finds it.
2. **Select** 2–4 user-visible themes, the biggest feature first. Refactors, internal plumbing and tooling are invisible to users: fold them into "fixes and polish", or leave them out.
3. **Write English first**, in the voice of the latest version's `en.txt`:
   - Short prose paragraphs, one per theme and about three in all, well under the App Store's 4000 characters.
   - **No bullet lists, headings or emoji.**
   - Speak to the user ("You can now…"), benefit first, then where to find it ("Turn it on in Settings").
   - Close with the sign-off the previous version used, such as a "plus fixes and polish" line and a thank-you.
4. **Translate natively**, not word for word:
   - Use the register the app's strings use, and each locale's typography, such as French spaced punctuation, as the project's localization skill says when it has one.
   - Match UI names, such as tab names and settings paths, to the app's localized strings: grep its `.strings` or `.xcstrings` files. Never invent a translation for a screen's name.
   - Keep the sign-off equivalent but idiomatic, as the previous version's files have it.
5. **Read each file back once** for tone, against the previous version's register.
