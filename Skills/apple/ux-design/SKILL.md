---
name: ux-design
description: Design screens and audit them so the app feels like Apple built it, by the Human Interface Guidelines and Apple's own apps. Use for a plan that changes what a screen shows, before presenting a visual change's screenshots, or for "how should this look", "sheet or push?", "where should this button go", "is this Apple-like", "UX review this screen". Seeing the running app is validate-ui's.
---

# UX Design

The app should feel like Apple could have shipped it. That's the developer's vision, in full in `Docs/vision.md` when the project has one, and Apple's [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/) are its rules.

- Justify every design decision by one of three: an HIG rule, a pattern an official Apple app shows, or an existing convention of the app's.
- When none applies, simplify until one does.
- Before proposing to redesign something deliberate, read the specs in the vault folder's `specs/` (`./Scripts/config.sh vault`) for earlier design decisions.
- When `.dev/skills/ux-design.md` exists, read it too: the project's own additions to this skill, such as the reference apps closest to its domain, in its order.

## Reference apps

Take patterns from the Apple apps closest to the screen's job, and name the source when you propose one ("Health does X for trends"). That no Apple app does it is a strong signal against it.

- **Settings / App Store / Music**: grouped forms, card layouts, horizontally scrolling shelves, promotional cards
- **Reminders / Calendar**: lists, scheduling, editing flows, inline pickers, sidebars on iPad and Mac
- **Notes / Freeform**: editing, folders, search, the Mac's three-column layout
- **Health**: data browsing, charts, highlights cards, per-metric detail pages
- **Wallet / Stocks**: amounts, transaction lists, per-item detail pages, charts and summaries
- **Fitness**: workout summaries, activity metrics, celebratory moments, the rings' progress language

## Design process (new feature)

1. **State the job** in one sentence: what the user is trying to do, and in what context. A quick entry on the go isn't a review on the couch or at the Mac.
2. **Map it to a native pattern**: a push, a sheet or a full-screen cover; a List, a grid or cards; a toolbar action or an inline button. Default to standard components: a custom control needs a justification.
3. **Sketch the hierarchy in text**, screen, sections and elements, before any code, with one primary action per screen.
4. **Walk the edges**: empty, loading, error, very long content and first run. An empty state gets a clear next action (`ContentUnavailableView`, or the project's own empty-state view).
5. **Hand off** to the project's view and navigation skills, when it has them, for the implementation's vocabulary.

## Audit checklist

- **Hierarchy**: one obvious primary action, and title style and toolbar placement consistent with sibling screens.
- **Navigation**: pushes to drill down, sheets for self-contained tasks with an explicit save and cancel, and a confirmation only for a destructive or unrecoverable action.
- **Touch and ergonomics**:
  - 44 pt minimum targets.
  - On the phone, primary actions reachable one-handed.
  - On the Mac, primary actions in the toolbar or a menu with a keyboard shortcut.
- **Text**:
  - Sentence-style capitalization in every locale, except where the HIG says otherwise.
  - No truncation at `extra-extra-large` Dynamic Type.
  - The longest locale, usually German, once the app ships in more than one.
- **Feedback**: every action acknowledges, by an animation (the project's animation tokens, when it has them), a haptic or a change of state, with progress for anything over about a second.
- **Appearance and accessibility**: dark mode, Reduce Motion, and VoiceOver labels on interactive elements.
- **Liquid Glass**: prominent actions use glass styles consistently, with no stray `.borderedProminent` or opaque custom chrome fighting the system look.

Validate the screen visually with the `validate-ui` skill, which says which variants a check takes.
