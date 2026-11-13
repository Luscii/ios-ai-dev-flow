---
name: writing-tickets
description: Split a spec into tickets that each land as one PR — propose the breakdown, then after approval write ticket notes in the vault's issues/ folder and task lines in the project's backlog. Also covers combining written tickets into bigger ones, triaging a needs-triage ticket, fetching a ticket, finding the next one, logging progress on it, and marking it done when its PR merges. Use when the developer says "break this into tickets", "create the tickets", "split the spec", "combine the tickets", "re-slice the tickets", "triage the tickets", "what's the next ticket", "fetch the ticket", "work on <ticket>", "the PR is merged", or right after a spec note is written.
---

# Writing Tickets

The project tracks work in the Obsidian vault, never on GitHub; never create GitHub issues. A ticket is a note in `issues/` plus a task line in the backlog that links to it. General backlog conventions (prefixes, priorities, release groups, the roadmap) are in the `roadmap` skill. This skill covers the ticket-specific parts.

- **Product folder**: the vault folder `./Scripts/config.sh vault` prints. Its last component, `<folder>` below, names the project's notes.
- **Specs**: `specs/`. Tickets link to their spec.
- **Ticket notes**: `issues/`
- **Backlog**: `<folder>-tasks.md`, section `## Tasks`. The `## Open` and `## Recently done` blocks are queries; never edit them.

When `.dev/skills/writing-tickets.md` exists, read it too: the project's own additions to this skill, such as a prefix or a criterion its tickets always carry.

## 1. Propose the breakdown

Read the spec, then propose the tickets in chat, in dependency order (blockers first). For each ticket give:

- title
- prefix
- one line on what it delivers
- blockers
- an estimate of counted lines

Wait for the developer to approve the breakdown before writing anything.

Size and shape rules (from `Docs/development-process.md`):

- **One ticket is one PR, at 150 lines up to the size target**: estimate from 150 added lines of logic and infrastructure up to the target, which `./Scripts/config.sh size.target` prints: hand-written Swift, scripts, build and tool config, and the development process's files (AGENTS.md, `Docs/development-process.md`, the skills, and the PR template). Tests, demo fixtures (what the config's `size.uncounted` leaves out, such as datasets and the previews' sample data), generated files, localizations, other docs, and assets don't count. Split anything estimated over the target. Code moved out of a file that stays, into a new type or file, counts every moved line as added, so estimate a refactor at the size of what it moves. A whole file that moves or is renamed between counted paths counts only its changed lines, since git reads it as a rename, and one moved into a counted path from one that isn't, such as out of `Tests/`, every line. Estimate from a measured draft rather than a guess: sketch the change, or measure what it touches, and count every added line, comments and blank lines included, as `pr-size.sh` does. A line that changes a word counts whole.
 A PR may still come out bigger than its estimate, up to the limit, `./Scripts/config.sh size.limit`. Below 150, combine the ticket with work in the same area (the same screens or Kits), since every PR carries about an hour of fixed cost whatever its size. A ticket under 150 is fine only when it must land alone: a schema change, an urgent fix, or nothing else nearby.
- **Bugs**: bugs on the same screen or Kit share one ticket. When you write a bug ticket and an open one covers the same screen or Kit, add the new bug to it instead. An unrelated bug, or an urgent one, gets its own ticket.
- **Slices are independently mergeable**: each one builds, passes tests, and leaves `main` releasable.
- **Flags**: if the feature's user-facing work spans more than one ticket, the first ticket that needs it adds the feature's development flag, and its user-facing tickets work behind that flag. The last ticket is "Launch \<feature\>", which deletes the flag.
- **Schema changes**: each change to the schema of the app's stored data, such as a SwiftData model's, gets its own ticket, which lands early and is final on merge.
- **Test data**: when the project has datasets (`.dev/datasets.md` lists them), a simulator check's rows come from one. A ticket whose check needs rows no recipe has names the recipe it adds or extends. Recipes are demo fixtures, so they don't count toward its estimate.
- **A new fixtures folder**: a ticket that adds a folder of demo fixtures the config's `size.uncounted` doesn't name yet is blocked by the PR that adds the folder's line there, an earlier ticket of the breakdown or a chore. The count reads the size rules of the config the task started with, so a line the ticket's own PR adds leaves its folder counted in that PR, and applies from the next task on.

## 2. Write the ticket notes

One file per ticket in `issues/`, named `<feature-slug>-NN-<slug>.md` and numbered from `01` in dependency order. Filenames must be unique across the vault, because wikilinks resolve by name.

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

`estimate:` is the ticket's estimate in counted lines, a whole number, from the breakdown the developer approved in step 1. `flow.sh start` refuses a ticket without it, so a ticket is sized, and split when it's too big, before its task starts. `merged.sh` sets the PR's counted size against it when the PR merges.

`status:` is `ready-for-agent`, the only one `flow.sh start` takes. A run's review writes `needs-triage` instead, for a ticket the developer triages first (see [Triaging](#triaging)).

Mention the flag in "What to build" when the ticket works behind one.

Acceptance criteria name the ticket's own outcome, never what the flow requires of every PR, such as its checks passing, or its `Changes/` file in the framework's own checkout: the flow already refuses a PR without them, and a criterion that repeats one goes stale when the process changes.

A visual ticket's criteria say how it's validated: the text sizes, devices and appearances to check, for each item. They always include the default text size for a layout change, since a layout fixed for large sizes can regress there. With the apple set, its `validate-ui` skill builds the simulator check's matrix from these criteria. Without it, the screens are checked as `.dev/skills/opening-pr.md` says, against each criterion as written.

**Findings from an audit**, such as a simulator pass over a screen, are triaged before they're written into a ticket:

- Check each against the design rules: the Human Interface Guidelines with the apple set's `ux-design` skill when the project has it, the Guidelines themselves in an Apple app without it, and the project's own rules in another app. Standard iOS behavior, such as a floating button over content at rest or the system navigation bar truncating its subtitle, isn't a finding. Leave it out, or name it as checked and left as it is.
- Verify each on the simulator as the ticket will describe it, so the ticket names the screen, the state and what breaks, and a fix can start from the code.
- Copy the screenshots a ticket cites into `issues/attachments/<ticket-note>/` in the vault, and link them from the note. A worktree's `.dev/review/` and `.dev/tasks/` are deleted with it.

## 3. Append the task lines

Append one line per ticket to `## Tasks` in `<folder>-tasks.md`, inside its release group (above the matching `Release: X.Y.Z` line), in the same order:

```
- [ ] <Prefix>: <title> [[<issue-note>]] <priority> 🆔 <id> ⛔ <blocker-id>, <blocker-id>
```

- `🆔` and `⛔` are the Tasks plugin's dependency fields. Ids are short kebab-case slugs, unique within the file. A line with no `⛔` can start immediately.
- The plugin only reads its signifiers (priority, `🆔`, `⛔`, `✅`) from the end of the line, so the wikilink goes before them.
- The note's link is the line's first: `merged.sh` ticks the first task line whose first link is the ticket's note and that carries its title, so another line that links the note later, such as a developer's answer, stays as it is, and so does another task's line that links it first.
- Keep the title identical in the task line and the note. The task line is the index; the note is the ticket.

## Combining written tickets

To bring written tickets up to the range of step 1, from 150 lines to the size target, propose the combined breakdown in chat as in step 1, with the tickets each new one replaces, and wait for approval. Then:

- Write one new note per combined ticket, carrying every acceptance criterion and comment of the notes it replaces, with the combined estimate as its `estimate:`, and give it its own task line and `🆔`.
- A needs-triage note it replaces gets a bullet in the new note's What to build that links it, where its what happened and evidence stay, and the comments carried from it end their headings with `(from [[<note>]])`. It has no criteria or `estimate:`, so the new note's are the ones the developer approves at the triage.
- Set each replaced note's `status:` to `superseded`, add `Superseded by [[<new-note>]].` under its title, and remove its task line.
- Point every `⛔` that named a replaced id at the new id, including the release and launch lines.

## Triaging

A run's review (`run-review` skill) writes each finding the developer chose to log as a ticket with `status: needs-triage`: what happened and its evidence, with no acceptance criteria or estimate yet, and a `Triage:` task line at the end of `## Tasks`. No agent starts one, and `flow.sh start` refuses it. Only the developer triages it, and an agent edits it at their word:

- **Into `ready-for-agent`**: the note gains its "What to build", acceptance criteria and `estimate:` as step 2 writes them, keeping what happened and its evidence. It links the spec of the area its fix changes, in `spec:` and `Spec:` as step 2 writes them, or has neither line when no spec covers that area. Its task line takes its prefix, priority, blockers and release group as step 3 writes them.
- **Combined**: with other tickets into one new ticket, as [Combining written tickets](#combining-written-tickets) says, when its fix measures below 150 lines, which step 1 combines with work in the same area.
- **Dropped**: its `status:` becomes `dropped`, with the developer's reason under its Comments, and its task line is removed.

A `Triage (dev-flow):` line is a dev-flow finding logged in the project's backlog, on a computer that names no folder for dev-flow's notes. Its note and line move to dev-flow's backlog when the developer triages it.

## Working from tickets

- **Next ticket**: the frontier is the open task lines whose `⛔` ids are all checked, less the `Triage:` lines, whose tickets wait for the developer's triage. Work top to bottom within it.
- **Fetching a ticket**: open the issue note (the task line links to it) and the spec it names. The developer normally names the ticket or pastes its task line. A criterion that asks for what the process has since replaced follows the process instead: say so in the ticket's Comments.
- **Progress**: append decisions and findings under `## Comments` as `### YYYY-MM-DD — <topic>`.
- **Too big**: if a ticket's estimate comes out over the size target, or the work heads past the limit, stop and propose a split before writing more code.
- **Done**: when the developer says the PR merged, review the run first (`run-review` skill). Then `./Scripts/merged.sh` in its worktree marks its ticket done right away. It ticks the task line and appends `✅ YYYY-MM-DD` with the merge date, since the Tasks plugin only stamps boxes ticked inside Obsidian. It sets the note's `status:` to `done`, and appends the PR's counted size against the note's `estimate:` to its Comments. A PR without a ticket needs nothing. Never move done items to the archive yourself.
