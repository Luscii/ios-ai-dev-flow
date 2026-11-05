---
name: ux-design
description: Act as a UX designer for the app — design new flows and audit existing screens against Apple's Human Interface Guidelines and the patterns of Apple's own apps (Fitness, Health, Wallet, Reminders, Calendar, Notes). Use when the developer says "how should this look/feel", "design the flow for X", "where should this button go", "is this Apple-like", "does this feel native", "sheet or push?", "UX review this screen", or before implementing any new screen whose interaction pattern isn't already decided. Required when a feature plan changes what a screen shows, and before presenting a visual change's screenshots.
---

# UX Design

The app should feel like Apple could have shipped it. That's the developer's vision for it, in full in `Docs/vision.md` when the project has one, and Apple's [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/) are its rules. Every design decision gets justified by one of: (a) an HIG rule, (b) a pattern visible in an official Apple app, or (c) an existing convention of the app's. If none applies, simplify until one does.

When `.dev/skills/ux-design.md` exists, read it too: the project's own additions to this skill, such as the reference apps closest to its domain, in its order.

## Reference apps (pattern sources)

Take patterns from the Apple apps closest to the screen's job:

- **Settings / App Store / Music** — grouped forms, card layouts, horizontally scrolling shelves, promotional cards
- **Reminders / Calendar** — lists, scheduling, editing flows, inline pickers, sidebars on iPad and Mac
- **Notes / Freeform** — editing, folders, search, the Mac's three-column layout
- **Health** — data browsing, charts, highlights cards, per-metric detail pages
- **Wallet / Stocks** — amounts, transaction lists, per-item detail pages, charts and summaries
- **Fitness** — workout summaries, activity metrics, celebratory moments, ring/progress visual language

When proposing a pattern, name the source ("Health does X for trends"). If no Apple app does it, that's a strong signal against it.

## Design process (new feature)

1. **State the job**: one sentence — what is the user trying to accomplish, in what context (a quick entry on the go ≠ a review on the couch or at the Mac)?
2. **Map to a native pattern**: navigation push vs sheet vs full-screen cover; List vs grid vs cards; toolbar action vs inline button. Default to standard components — custom controls need a justification.
3. **Sketch the hierarchy in text** (screen → sections → elements) before any code. One primary action per screen.
4. **Walk the edges**: empty state, loading, error, very long content, first-run. Empty states get a clear next action (`ContentUnavailableView`, or the project's own empty-state view).
5. Hand off to the project's view and navigation skills when it has them, for implementation vocabulary.

## Audit checklist (existing screen)

- **Hierarchy**: is the primary action obvious and singular? Title style and toolbar placement consistent with sibling screens?
- **Navigation**: pushes for drill-down, sheets for self-contained tasks with explicit save/cancel, confirmation only for destructive/unrecoverable actions.
- **Touch & ergonomics**: 44pt minimum targets; primary actions reachable one-handed on the phone, and in the toolbar or a menu with a keyboard shortcut on the Mac.
- **Text**: sentence-style capitalization in all locales except where HIG says otherwise; no truncation at `extra-extra-large` Dynamic Type; check the longest locale (usually German) once the app ships in more than one.
- **Feedback**: every action acknowledges — animation (the project's animation tokens, when it has them), haptic, or state change. Progress for anything > ~1s.
- **Dark mode, Reduce Motion, VoiceOver labels** on interactive elements.
- **Liquid Glass**: prominent actions use glass styles consistently — no stray `.borderedProminent` or opaque custom chrome fighting the system look.

Validate visually with the `validate-ui` skill (screenshots in both modes + large type), and consult the specs in the vault folder's `specs/` (`./Scripts/config.sh vault`) for prior design decisions before proposing a redesign of something deliberate.
