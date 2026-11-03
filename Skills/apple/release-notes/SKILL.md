---
name: release-notes
description: Write local App Store release-note files for a Tepuy version in all store locales. Use when the user asks to draft, generate, or translate What's New text. This skill does not upload live App Store Connect metadata; use update-app-store-metadata for that.
---

# App Store Release Notes

This skill drafts files only. For live App Store Connect updates after the files are ready, use the `update-app-store-metadata` skill.

Notes live at `Docs/AppStore/ReleaseNotes/<version>/<locale>.txt` — one file per store locale: **de, en, es, fr, it, nl, pt-PT** (note: no en-GB folder; the store reuses `en`).

## Process

1. **Gather what shipped**: `git log --oneline <last-release-tag-or-version-commit>..HEAD`, plus `.scratch/` PRDs and `~/Vaults/Brain/personal/tepuy` notes if a feature needs product framing. Confirm the version number against `MARKETING_VERSION` in `Project.swift`.
2. **Select**: 2–4 user-visible themes. Lead with the biggest feature. Internal refactors, sync plumbing, and tooling changes are invisible to users — fold them into "fixes and polish" or omit.
3. **Write the English version first**, then translate.

## Voice & format (match existing versions — read the most recent version's `en.txt` under `Docs/AppStore/ReleaseNotes/` for the canonical tone)

- Short prose paragraphs, **no bullet lists, no headings, no emoji**.
- Speak to the user ("Your workouts now show up…"), benefit-first, then where to find it ("Turn it on in Settings → Integrations").
- One paragraph per theme; ~3 paragraphs, well under 4000 chars (App Store limit).
- Close with the recurring sign-off pattern: a "plus fixes and polish" line and "Thanks for training with us."

## Translation rules

- Translate **natively per locale**, not word-for-word — same rules as the `localization` skill (informal "tú"/"du"/"je" register, locale-correct typography like French spaced punctuation).
- UI names mentioned in notes (tab names, settings paths) must match the app's actual localized strings in `LocalizationKit` — grep the `.strings` files; never invent a translation for a screen name.
- Keep the sign-off equivalent but idiomatic per language (e.g. es: "Y los retoques de siempre. Gracias por entrenar con nosotros.").

## Done when

- [ ] 7 files created under `Docs/AppStore/ReleaseNotes/<version>/`
- [ ] UI names cross-checked against `.strings` files
- [ ] Each file read back once for tone, matching the previous version's register
