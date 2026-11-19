---
name: roadmap
description: Read and update the vault's product roadmap and the backlog's plain task lines and release groups. Use for "what's on the roadmap", "what's planned for 1.12", "add X to the backlog", "add a feature idea", "mark X shipped", "plan the next release", or when shipped work should show there. A spec's tickets are writing-tickets'.
---

# Roadmap & Backlog

The product docs are in the vault folder `./Scripts/dev config vault` prints. Its last component is `<folder>` below, and the hub note is the folder's `YYYY-MM-DD-HHMM-<folder>.md`. Put each piece of information in the document whose job it is:

| File | Job | Touch it for |
|---|---|---|
| `YYYY-MM-DD-HHMM-product-roadmap.md` | **Implementation status** across the product's pillars, the roadmap's own sections | Marking things shipped or planned, adding items to a pillar |
| `<folder>-tasks.md` | **Flat actionable backlog** (Obsidian Tasks plugin) | Concrete work items, release milestones, priorities, dates |

An idea enters the roadmap as a 📋 item, becomes tasks once actionable, and its item flips to ✅ when shipped. Done tasks are archived to `archive/<folder>-tasks-done.md`. A folder with no roadmap note keeps the backlog alone, and the roadmap's steps below wait until the developer starts one.

When `.dev/skills/roadmap.md` exists, read it too: the project's own additions to this skill, such as its pillars, a marker of its own, or another folder of the vault it keeps.

## Reading

- The next release's scope: the open tasks in `<folder>-tasks.md` above the next `Release: X.Y.Z` line, since tasks are grouped by release, separated by blank lines.
- Overall status: the roadmap note's markers, ✅ shipped and 📋 planned, and any the project's notes add. For recent work, cross-check ✅ against the git log when it matters.

## Updating the backlog

Append to the `## Tasks` section, the source of truth; the `## Open` block is a query, never edited:

```
- [ ] <Prefix>: <description> <priority emoji> 📅 YYYY-MM-DD
```

- Prefixes: the ones the backlog already uses, such as `Feature:`, `UI:`, `Maintenance:`, `Localization:` and `Release:`. Add one only when none fits.
- Priority: 🔺 highest, ⏫ high, 🔼 medium, 🔽 low, ⏬ lowest, one or none.
- 📅 only for items that must surface in the cross-area dashboards, and always on a release: plain features stay undated, ordered by priority.
- Put each task in its release group, above the matching `Release: X.Y.Z` line, in that form, which `dev merged` ticks when a dev-flow-work release's PR merges.
- Marking a task done, but a ticket's, whose line `dev merged` ticks on its PR's merge: tick it and append `✅ YYYY-MM-DD`, since the Tasks plugin stamps only boxes ticked inside Obsidian. Never move done items to the archive: that's the developer's weekly review.

## Updating the roadmap

- Match its structure: numbered items under `###` sub-sections, status emoji first.
- Shipping a feature: flip 📋 to ✅ in the roadmap note and tick its task in `<folder>-tasks.md`, keeping the two consistent.
- A new committed feature: a 📋 item under its pillar.
- Keep the frontmatter (`source-project: <folder>`) and the `[[wikilinks]]`, and don't restructure sections unasked.

When a feature lands or a release is cut, offer to sync the vault: flip the roadmap's markers, tick tasks, and note anything shipped that was never tracked.
