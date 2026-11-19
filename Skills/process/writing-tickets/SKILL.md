---
name: writing-tickets
description: Split an approved spec into one-PR tickets (breakdown first, notes and backlog lines once approved), combine or triage written tickets, and find, fetch or log progress on one. Use right after a spec is written, or for "break this into tickets", "combine the tickets", "triage the tickets", "what's next", "work on <ticket>". Plain backlog lines and the roadmap are roadmap's.
---

# Writing Tickets

Work is tracked in the vault, never on GitHub: never create a GitHub issue. A ticket is a note in `issues/` and a task line in the backlog that links to it. The backlog's general conventions, its prefixes, priorities, release groups and the roadmap, are the `roadmap` skill's.

- **Product folder**: the vault folder `./Scripts/dev config vault` prints. Its last component is `<folder>` below.
- **Specs**: `specs/`, which tickets link to. **Ticket notes**: `issues/`.
- **Backlog**: `<folder>-tasks.md`, section `## Tasks`. Never edit its `## Open` and `## Recently done` blocks, which are queries.

When `.dev/skills/writing-tickets.md` exists, read it too: the project's own additions to this skill, such as a prefix or a criterion its tickets always carry.

## 1. Propose the breakdown

Read the spec, then propose the tickets in the chat in dependency order, blockers first, each with its title, prefix, one line on what it delivers, blockers, and estimate of counted lines. Write nothing until the developer approves the breakdown.

- **Size**: one ticket is one PR, estimated from 150 counted lines up to `./Scripts/dev config size.target`, and split when over it; a PR may still land up to `size.limit`. Counted lines are as `Docs/development-process.md` ("Size limit") defines them, the process's files included; demo fixtures, such as datasets and the previews' sample data, are the config's `size.uncounted`. A ticket split after its task started is narrowed in place to the part the task keeps, with the rest in new notes and task lines: the next `dev flow` stops on the note's change, and the task takes the note as it is now, with `dev task classify` at S1 or the return the stop names later, with no restart.
- **Measure, don't guess**: sketch the change, or measure what it touches, and count every added line as `dev pr-size` does, comments and blank lines included; a line that changes one word counts whole. Code moved out of a file that stays counts every moved line, so a refactor is the size of what it moves. A whole file that moves or is renamed between counted paths counts only its changed lines, and one moved into a counted path from one that isn't, such as out of `Tests/`, every line.
- **Below 150**, combine the ticket with work in the same area, the same screens or Kits: every PR carries about an hour of fixed cost. A ticket under 150 stands alone only when it must: a schema change, an urgent fix, or nothing else nearby.
- **Bugs** on the same screen or Kit share one ticket: add a new bug to an open ticket that covers its screen or Kit. An unrelated or urgent bug gets its own.
- **Each slice merges alone**: it builds, passes its tests, and leaves `main` releasable.
- **Flags**: when a feature's user-facing work spans more than one ticket, the first ticket that needs it adds the feature's development flag, its user-facing tickets work behind it, and the last ticket, "Launch \<feature\>", deletes it.
- **A schema change** to the app's stored data, such as a SwiftData model's, gets its own ticket, which lands early and is final once merged.
- **Test data**: with datasets (`.dev/datasets.md`), a ticket whose simulator check needs rows no recipe has names the recipe it adds or extends. Recipes are demo fixtures, so they don't count toward its estimate.
- **A new fixtures folder** that `size.uncounted` doesn't name yet: the ticket is blocked by the PR that adds the folder's line there, an earlier ticket or a chore, since a PR's count reads the config its task started with.

## 2. Write the ticket notes

One file per ticket in `issues/`, named `<feature-slug>-NN-<slug>.md`, numbered from `01` in dependency order. A filename must be unique across the vault, since wikilinks resolve by name.

```markdown
---
date: YYYY-MM-DD
tags: [<folder>, issue]
type: task
status: ready-for-agent
estimate: <counted lines>
source-project: <folder>
spec: "[[<spec-note-name>]]"
---

# <Title>

Spec: [[<spec-note-name>]]

## What to build

<One paragraph from the user's perspective.>

## Blocked by

- [[<blocking-ticket-note>]], or "None (can start immediately)"

## Acceptance criteria

- [ ] <Observable, testable outcome>

## Comments
```

- `estimate:` is the approved breakdown's estimate, a whole number of counted lines. `dev flow start` refuses a ticket without it, and `dev merged` sets the PR's counted size against it.
- `status:` is `ready-for-agent`, the only status `dev flow start` takes. A run's review writes `needs-triage` (see [Triaging](#triaging)).
- What to build names the flag the ticket works behind, if any.
- Acceptance criteria name the ticket's own outcome, never what the flow requires of every PR, such as its checks passing or a `Changes/` file in the framework's checkout: the flow enforces those, and a criterion that repeats one goes stale.
- A visual ticket's criteria say how it's validated, item by item: the text sizes, devices and appearances to check, always including the default text size for a layout change. With the apple set, its `validate-ui` skill builds the simulator check's matrix from them; without it, the screens are checked against each criterion as `.dev/skills/opening-pr.md` says.

**Findings from an audit**, such as a simulator pass over a screen, are triaged before they go into a ticket:

- Check each against the design rules: the Human Interface Guidelines with the apple set's `ux-design` skill when the project has it, the Guidelines themselves in an Apple app without it, and the project's own rules in another app. Standard iOS behavior, such as a floating button over content at rest or the navigation bar truncating its subtitle, isn't a finding: leave it out, or name it as checked and left as it is.
- Verify each on the simulator as the ticket will describe it, so the ticket names the screen, the state and what breaks.
- Copy the screenshots a ticket cites into `issues/attachments/<ticket-note>/` in the vault, and link them from the note: a worktree's `.dev/review/` and `.dev/tasks/` go with it.

## 3. Append the task lines

Append one line per ticket to `## Tasks` in `<folder>-tasks.md`, in the breakdown's order, inside its release group, above the matching `Release: X.Y.Z` line:

```
- [ ] <Prefix>: <title> [[<issue-note>]] <priority> 🆔 <id> ⛔ <blocker-id>, <blocker-id>
```

- The title is the note's, word for word, and the note's link comes right after it, as the line's first link: `dev merged` ticks the first line whose first link is the note and that carries its title.
- The Tasks plugin reads its signifiers (priority, `🆔`, `⛔`, `✅`) only at the line's end, so they go after the link.
- `🆔` and `⛔` are the plugin's dependency fields: an id is a short kebab-case slug, unique in the file, and a line with no `⛔` can start at once.

## Combining written tickets

To bring written tickets into step 1's range, propose the combined breakdown in the chat as step 1 does, naming the tickets each new one replaces, and wait for approval. Then:

- Write one new note per combined ticket, with every acceptance criterion and comment of the notes it replaces and their combined `estimate:`, and give it its own task line and `🆔`.
- A needs-triage note it replaces gets a bullet in the new note's What to build that links it, where its account and evidence stay, and each comment carried from it ends its heading with `(from [[<note>]])`. Such a note has no criteria or estimate, so the new note's are the ones the developer approves at the triage.
- In each replaced note, set `status: superseded` and add `Superseded by [[<new-note>]].` under its title, and remove its task line.
- Point every `⛔` that named a replaced id at the new one, the release and launch lines included.

## Triaging

A run's review (`run-review` skill) writes each finding the developer chose as a `needs-triage` ticket: what happened and its evidence, and a skill finding's proposed change, with no criteria or estimate yet, and a `Triage:` task line at the end of `## Tasks`. No agent starts one, and `dev flow start` refuses it. Only the developer triages it, and an agent edits it at their word:

- **Ready**: `status: ready-for-agent`, with What to build, acceptance criteria and `estimate:` as step 2 writes them, keeping what happened and its evidence. It links the spec of the area its fix changes, in `spec:` and `Spec:`, or has neither when no spec covers that area. Its task line takes a prefix, priority, blockers and release group as step 3 writes them.
- **Combined** with other tickets, as [Combining written tickets](#combining-written-tickets) says, when its fix measures below 150 lines.
- **Dropped**: `status: dropped`, with the developer's reason under its Comments, and its task line removed.

A `Triage (dev-flow-work):` line is a dev-flow-work finding logged in the project's backlog, on a computer that names no folder for dev-flow-work's notes: its note and line move to dev-flow-work's backlog at the triage.

## Working from tickets

- **The next ticket**: the open task lines whose `⛔` ids are all ticked, less the `Triage:` lines, top to bottom.
- **Fetching a ticket**, which the developer names or pastes: open its note, which its task line links, and the spec the note names. A criterion that asks for what the process has since replaced follows the process instead: say so in its Comments.
- **Progress**: append decisions and findings under `## Comments`, as `### YYYY-MM-DD — <topic>`.
- **Done**: once the PR merged and its run is reviewed, as AGENTS.md says, `dev merged` marks the ticket done: it ticks the task line with `✅ <merge date>`, sets `status: done`, and writes the PR's counted size against the estimate in its Comments. A PR without a ticket needs nothing. A review ticket, which lands no PR, is done once the developer approves its fix tickets: tick its task line with `✅ <date>` and set `status: done`. Never move done items to the archive yourself.
