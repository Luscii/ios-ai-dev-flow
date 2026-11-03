---
name: ux-design
description: Act as a UX designer for Tepuy — design new flows and audit existing screens against Apple's Human Interface Guidelines and the patterns of Apple's own apps (Fitness, Health, Reminders, Calendar). Use when the user says "how should this look/feel", "design the flow for X", "where should this button go", "is this Apple-like", "does this feel native", "sheet or push?", "UX review this screen", or before implementing any new screen whose interaction pattern isn't already decided. Required when a feature plan changes what a screen shows, and before presenting a visual change's screenshots.
---

# UX Design

Tepuy should feel like Apple could have shipped it. That's Javier's vision for the app, in full in `Docs/vision.md`, and Apple's [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/) are its rules. Every design decision gets justified by one of: (a) an HIG rule, (b) a pattern visible in an official Apple app, or (c) an existing Tepuy convention. If none applies, simplify until one does.

## Reference apps (pattern sources, in priority order)

1. **Fitness** — workout summaries, activity metrics, celebratory moments, ring/progress visual language
2. **Health** — data browsing, charts, highlights cards, per-metric detail pages
3. **Reminders / Calendar** — lists, scheduling, editing flows, inline pickers
4. **App Store / Music** — card layouts, horizontally scrolling shelves, promotional cards

When proposing a pattern, name the source ("Health does X for trends"). If no Apple app does it, that's a strong signal against it.

## Design process (new feature)

1. **State the job**: one sentence — what is the user trying to accomplish, in what context (mid-workout with sweaty hands ≠ couch browsing)?
2. **Map to a native pattern**: navigation push vs sheet vs full-screen cover; List vs grid vs cards; toolbar action vs inline button. Default to standard components — custom controls need a justification.
3. **Sketch the hierarchy in text** (screen → sections → elements) before any code. One primary action per screen.
4. **Walk the edges**: empty state, loading, error, very long content, first-run. Empty states get a clear next action (Tepuy's `EmptyStateView` pattern).
5. Hand off to `adding-view` / `adding-navigation` skills for implementation vocabulary.

## Audit checklist (existing screen)

- **Hierarchy**: is the primary action obvious and singular? Title style and toolbar placement consistent with sibling screens?
- **Navigation**: pushes for drill-down, sheets for self-contained tasks with explicit save/cancel (`EditorToolbar`), confirmation only for destructive/unrecoverable actions.
- **Touch & ergonomics**: 44pt minimum targets; primary actions reachable one-handed (bottom-aligned in active-workout contexts).
- **Text**: sentence-style capitalization in all locales except where HIG says otherwise; no truncation at `extra-extra-large` Dynamic Type; check the longest locale (usually German).
- **Feedback**: every action acknowledges — animation (DesignAnimation tokens), haptic, or state change. Progress for anything > ~1s.
- **Dark mode, Reduce Motion, VoiceOver labels** on interactive elements.
- **Liquid Glass**: prominent actions use glass styles consistently — no stray `.borderedProminent` or opaque custom chrome fighting the system look.

Validate visually with the `validate-ui` skill (screenshots in both modes + large type), and consult the specs in `~/Vaults/Brain/javier/personal/product/tepuy/specs/` for prior design decisions before proposing a redesign of something deliberate.
