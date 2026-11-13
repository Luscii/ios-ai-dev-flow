---
name: roadmap
description: Read and update the project's product docs in the Obsidian vault — product roadmap and task backlog. Use when the developer says "what's on the roadmap", "what's next", "add X to the backlog", "mark X as shipped/done", "plan the next release", "what's planned for 1.12", "add a feature idea", "update the roadmap", or when shipped work should be reflected in product docs.
---

# Roadmap & Backlog

Product docs live in the vault folder `./Scripts/config.sh vault` prints (access already granted). Its last component, `<folder>` below, names the project's notes: the hub note is the folder's `YYYY-MM-DD-HHMM-<folder>.md`. Two documents with distinct jobs — put information in the right one:

| File | Job | When to touch |
|---|---|---|
| `YYYY-MM-DD-HHMM-product-roadmap.md` | **Implementation status** across the product's pillars, the roadmap's own sections | Marking things shipped/planned, adding items to a pillar |
| `<folder>-tasks.md` | **Flat actionable backlog** (Obsidian Tasks plugin) | Concrete work items, release milestones, priorities, dates |

Vision flows downstream: an idea enters the roadmap as a 📋 item, becomes tasks when actionable, and the roadmap item flips to ✅ when shipped. Done tasks are archived to `archive/<folder>-tasks-done.md`. A folder with no roadmap note keeps the backlog alone: everything below about the roadmap waits until the developer starts one.

When `.dev/skills/roadmap.md` exists, read it too: the project's own additions to this skill, such as its pillars, a marker of its own, or another folder of the vault it keeps.

## Reading ("what's next", "what's planned")

- Next release scope: open tasks in `<folder>-tasks.md` above the next `Release: X.Y.Z 📅` milestone line — tasks are grouped by release, separated by blank lines.
- Overall status: the roadmap note's markers — ✅ shipped, 📋 planned, and any the project's notes add.
- Don't trust ✅ blindly for recent work — cross-check against recent git log when it matters.

## Updating the backlog (`<folder>-tasks.md`)

Append to the `## Tasks` section (the source of truth — the `## Open` block is a query, never edit it):

```
- [ ] <Prefix>: <description> <priority emoji> 📅 YYYY-MM-DD
```

- Prefixes: the ones the backlog already uses, such as `Feature:`, `UI:`, `Maintenance:`, `Localization:` and `Release:`. Add a new one only when none fits.
- Priority emojis: 🔺 highest, ⏫ high, 🔼 medium, 🔽 low, ⏬ lowest — one or none.
- 📅 dates only for items that must surface in the cross-area dashboards (releases always have one); plain features stay undated, ordered by priority.
- Place the task in the correct release group (before the matching `Release: X.Y.Z` line, in that form, which `merged.sh` ticks when a dev-flow release's PR merges).
- Marking done: check the box and append `✅ YYYY-MM-DD`. The Tasks plugin only stamps boxes ticked inside Obsidian, so a box ticked by editing the file needs the date written out. Never move done items to the archive yourself; that's the developer's weekly review.

## Updating the roadmap

- Match the existing structure: numbered items under `###` sub-sections, status emoji first.
- Shipping a feature: flip 📋 → ✅ in the roadmap note AND check off the matching task in `<folder>-tasks.md` — keep the two consistent.
- New committed feature: add a 📋 item under the right pillar.
- Keep frontmatter intact (`source-project: <folder>`); preserve `[[wikilinks]]`; don't restructure sections without being asked.

## After shipping work in the repo

When a feature lands (or a release is cut), proactively offer to sync the vault: flip roadmap markers, check off tasks, and note anything shipped that was never tracked.
