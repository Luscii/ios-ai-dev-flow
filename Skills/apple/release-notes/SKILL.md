---
name: release-notes
description: Write local App Store release-note files for a version of the app in all store locales. Use when the developer asks to draft, generate, or translate What's New text. This skill does not upload live App Store Connect metadata.
---

# App Store Release Notes

This skill drafts files only. Live App Store Connect updates after the files are ready go through the project's own skill for them, when it has one.

When `.dev/skills/release-notes.md` exists, read it first: the project's own additions to this skill, such as its store locales, its sign-off, and where its product framing lives.

Notes live at `Docs/AppStore/ReleaseNotes/<version>/<locale>.txt` — one file per store locale: the locales are the files of the most recent version's folder, unless the project's notes say otherwise. For a first version, with no folder before it, ask the developer for the store locales and write them in `.dev/skills/release-notes.md`. A locale the store fills from another, as English (U.K.) can from `en`, has no file of its own.

## Process

1. **Gather what shipped**: `git log --oneline <last-release-tag-or-version-commit>..HEAD`, plus the specs in the vault folder (`./Scripts/config.sh vault`) if a feature needs product framing. Confirm the version number against the `MARKETING_VERSION` build setting, where the `bump-version` skill finds it.
2. **Select**: 2–4 user-visible themes. Lead with the biggest feature. Internal refactors, sync plumbing, and tooling changes are invisible to users — fold them into "fixes and polish" or omit.
3. **Write the English version first**, then translate.

## Voice & format (match existing versions — read the most recent version's `en.txt` under `Docs/AppStore/ReleaseNotes/` for the canonical tone)

- Short prose paragraphs, **no bullet lists, no headings, no emoji**.
- Speak to the user ("You can now…"), benefit-first, then where to find it ("Turn it on in Settings").
- One paragraph per theme; ~3 paragraphs, well under 4000 chars (App Store limit).
- Close with the recurring sign-off the previous version used, such as a "plus fixes and polish" line and a thank-you.

## Translation rules

- Translate **natively per locale**, not word-for-word, in the register the app's strings use, with each locale's typography, such as French spaced punctuation. The project's localization skill, when it has one, has its rules.
- UI names mentioned in notes (tab names, settings paths) must match the app's actual localized strings — grep its `.strings` or `.xcstrings` files; never invent a translation for a screen name.
- Keep the sign-off equivalent but idiomatic per language, as the previous version's files have it.

## Done when

- [ ] One file per store locale created under `Docs/AppStore/ReleaseNotes/<version>/`
- [ ] UI names cross-checked against `.strings` files
- [ ] Each file read back once for tone, matching the previous version's register
