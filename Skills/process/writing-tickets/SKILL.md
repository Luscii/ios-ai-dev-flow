---
name: writing-tickets
description: Split an approved spec into one-PR tickets (breakdown first, notes and backlog lines once approved), combine or triage written tickets, and find, fetch or log progress on one. Use right after a spec is written, or for "break this into tickets", "combine the tickets", "triage the tickets", "what's next", "work on <ticket>". Plain backlog lines and the roadmap are roadmap's.
---

# Writing Tickets

Work is tracked in the vault, never on GitHub: never create a GitHub issue. A ticket is a note in `issues/` and a task line in the backlog that links to it. The backlog's general conventions, its prefixes, priorities, release groups and the roadmap, are the `roadmap` skill's.

- **Product folder**: the vault folder `./Scripts/config.sh vault` prints. Its last component is `<folder>` below.
- **Specs**: `specs/`, which tickets link to.
- **Ticket notes**: `issues/`.
- **Backlog**: `<folder>-tasks.md`, section `## Tasks`. Never edit its `## Open` and `## Recently done` blocks, which are queries. A vault with no backlog file yet gets one with the first ticket: `<folder>-tasks.md`, with a `## Tasks` section, which the task lines go in.

When `.dev/skills/writing-tickets.md` exists, read it too: the project's own additions to this skill, such as a prefix or a criterion its tickets always carry.

## 1. Propose the breakdown

1. Read the spec.
2. Propose the tickets in the chat in dependency order, blockers first, each with its title, prefix, one line on what it delivers, blockers, and estimate of added lines.
3. Write nothing until the developer approves the breakdown.

A bug fix or a chore the developer reports in the chat has no spec, and gets its ticket the same way. Propose it in the chat, with its title, prefix, what it delivers and its measured estimate. Once the developer approves it, write its note and task line, with neither `spec:` nor `Spec:` when no spec covers its area.

### Sizing a ticket

- **Size**: one ticket is one PR, estimated from 150 added lines up to `./Scripts/config.sh size.target`, and split when over it. A PR may still land up to `size.limit`. Every added line counts, as `Docs/development-process.md` ("Size limit") says: tests, fixtures, generated files and docs as code does.
- **Measure, don't guess**: sketch the change, or measure what it touches, and count every added line as `pr-size.sh` does, comments and blank lines included.
  - A line that changes one word counts whole.
  - Code moved out of a file that stays counts every moved line, so a refactor is the size of what it moves.
  - A whole file that moves or is renamed counts only its changed lines.
  - A member whose kind or place the change alters, such as an instance method made static, counts its whole body where the project's formatter orders a type's members, since the format check moves it.
- **A note's word is a guess**: check a size or a criterion that a note, an audit or an accepted finding gives against the code as it is, before you write the ticket. Measure the size, and read the criterion against what the code already does: it may ask for what is there, or for a change to a text that doesn't exist.
- **A part left to the design**: an estimate measures only what the ticket pins. A ticket that leaves a decision to its design is sized with room for it, or that part is settled before the breakdown.
- **Below 150**, combine the ticket with work in the same area, the same screens or Kits: every PR carries about an hour of fixed cost. A ticket under 150 stands alone only when it must: a schema change, an urgent fix, or nothing else nearby.
- **A ticket split after its task started** is narrowed in place to the part the task keeps, with the rest in new notes and task lines. That changes the ticket's scope under a started task, so have the task take it as AGENTS.md says: `task.sh classify` while S1 is active, and later `task.sh back S1 --reason <what changed>`, or `task.sh back S2 --reason <what changed>` once S3 has a result. The task takes the note as it is now, and isn't started again.

### What goes in one ticket

- **Each slice merges alone**: it builds, passes its tests, and leaves `main` releasable.
- **Bugs** on the same screen or Kit share one ticket: add a new bug to an open ticket that covers its screen or Kit. An unrelated or urgent bug gets its own.
- **Flags**, in a project whose config gives `flags`: when a feature's user-facing work spans more than one ticket, the first ticket that needs it adds the feature's development flag, its user-facing tickets work behind it, and the last ticket, "Launch \<feature\>", deletes it.
- **A schema change** to the app's stored data, such as a SwiftData model's, gets its own ticket, which lands early and is final once merged.
- **Test data**: when `.dev/datasets.md` exists, a ticket whose simulator check needs rows no recipe has names the recipe it adds or extends, which its estimate counts as every line.

### Risks and kind

Say in each ticket which risk it raises, or that it raises none:

- Check each criterion's files against the config's risks (`./Scripts/config.sh risks`: their `detect` patterns, `publicAPI` and `publicProtocols`).
- Where the project gives each change a kind, such as a major version's, check which kind each criterion's change is too.
- A breakdown that promises a routine task, or a minor change, mustn't hold a criterion that makes it a design task or a major one.
- `publicAPI` reads every changed line of a public declaration's signature. The value of a public stored property with no declared type is part of it, such as a schema, a prompt or a default kept in a constant. So find the declaration that holds each text a criterion changes, and see whether it's public and whether its value counts, as `Docs/development-process.md` (S1, under "The stages") says of each detector.
- Check a criterion that changes a refusal or a denial against the tests and the dated decisions that pin it.
- Before the ticket says a test stays or changes, read the test it names as pinning a behaviour through its body, the state it sets up included: its name says only what it was written for.

## 2. Write the ticket notes

One file per ticket in `issues/`, named `<feature-slug>-NN-<slug>.md`, numbered from `01` in dependency order. A filename must be unique across the vault, since wikilinks resolve by name.

```markdown
---
date: YYYY-MM-DD
tags: [<folder>, issue]
type: task
status: ready-for-agent
estimate: <added lines>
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

- `estimate:` is the approved breakdown's estimate, a whole number of added lines, written before the ticket's task starts. `merged.sh` sets the PR's counted size against it.
- A review ticket's note has no `estimate:`, since it lands no PR, and its task line takes the `Review:` prefix.
- `status:` is `ready-for-agent`, the only status `flow.sh start` takes. A run's review writes `needs-triage` (see [Triaging](#triaging)).
- What to build names the flag the ticket works behind, if any.
- Acceptance criteria name the ticket's own outcome, never what the flow requires of every PR, such as its checks passing or a `Changes/` file in the framework's checkout. The flow enforces those, and a criterion that repeats one goes stale.
- A visual ticket's criteria say how it's validated, item by item: the variants its change affects, and only those, such as an appearance, a text size, a language or a device.
  - Previews check those variants.
  - The simulator checks the interactions in one appearance at the default text size, and a variant previews can't show.
  - With the apple set, its `validate-ui` skill builds the simulator check's matrix from them; without it, the screens are checked against each criterion as `.dev/skills/opening-pr.md` says.

**Findings from an audit**, such as a simulator pass over a screen, are triaged before they go into a ticket:

- Check each against the design rules: the Human Interface Guidelines with the apple set's `ux-design` skill when the project has it, the Guidelines themselves in an Apple app without it, and the project's own rules in another app. Standard iOS behavior, such as a floating button over content at rest or the navigation bar truncating its subtitle, isn't a finding: leave it out, or name it as checked and left as it is.
- Verify each on the simulator as the ticket will describe it, so the ticket names the screen, the state and what breaks.
- Copy the screenshots a ticket cites into `issues/attachments/<ticket-note>/` in the vault, and link them from the note: a worktree's `.dev/review/` and `.dev/tasks/` go with it.

## 3. Append the task lines

Append one line per ticket to `## Tasks` in `<folder>-tasks.md`, in the breakdown's order, inside its release group, above the matching `Release: X.Y.Z` line:

```
- [ ] <Prefix>: <title> [[<issue-note>]] <priority> 🆔 <id> ⛔ <blocker-id>, <blocker-id>
```

- The title is the note's, word for word, and the note's link comes right after it, as the line's first link. `merged.sh` ticks the line whose first link is the note: the first that carries its title, or else the first.
- The Tasks plugin reads its signifiers (priority, `🆔`, `⛔`, `✅`) only at the line's end, so they go after the link.
- `🆔` and `⛔` are the plugin's dependency fields: an id is a short kebab-case slug, unique in the file, and a line with no `⛔` can start at once.

## Combining written tickets

To bring written tickets into step 1's range, propose the combined breakdown in the chat as step 1 does, naming the tickets each new one replaces, and wait for approval. Then:

- Write one new note per combined ticket, with every acceptance criterion and comment of the notes it replaces and their combined `estimate:`, and give it its own task line and `🆔`.
- A needs-triage note it replaces gets a bullet in the new note's What to build that links it, where its account and evidence stay, and each comment carried from it ends its heading with `(from [[<note>]])`.
  - A skill gap's bullet also names the skill and says what it should say, as the developer triaged it.
  - Such a note has no criteria or estimate, so the new note's are the ones the developer approves at the triage, measured and checked against the code as step 1 says of a note's word.
- In each replaced note, set `status: superseded` and add `Superseded by [[<new-note>]].` under its title, and remove its task line.
- Point every `⛔` that named a replaced id at the new one, the release and launch lines included.

## Triaging

A `needs-triage` ticket is one a run's review wrote (`run-review` skill): a finding or a skill gap the developer chose, or a review finding they accepted or a Low left unfixed that they picked.

- It holds what happened and its evidence, and for a skill gap the skill to change or add and what it should say. It has no criteria or estimate yet.
- Its task line is a `Triage:` line at the end of `## Tasks`.
- No agent starts one, and `flow.sh start` refuses it.

Only the developer triages it, and an agent edits it at their word, one of three ways:

- **Ready**: set `status: ready-for-agent`, with What to build, acceptance criteria and `estimate:` as step 2 writes them, keeping what happened and its evidence.
  - Check its size and its criteria against the code first, as step 1 says of a note's word: the note's own are guesses.
  - A skill gap's What to build keeps the skill it names and what that should say, as the developer triaged it.
  - It links the spec of the area its fix changes, in `spec:` and `Spec:`, or has neither when no spec covers that area.
  - Its task line takes a prefix, priority, blockers and release group as step 3 writes them.
- **Combined** with other tickets, as [Combining written tickets](#combining-written-tickets) says, when its fix measures below 150 lines.
- **Dropped**: set `status: dropped`, with the developer's reason under its Comments, and remove its task line.

A `Triage (dev-flow-work):` line is a dev-flow-work finding or skill gap logged in the project's backlog, on a computer that names no folder for dev-flow-work's notes: its note and line move to dev-flow-work's backlog at the triage.

## Working from tickets

- **The next ticket**: the open task lines whose `⛔` ids are all ticked, less the `Triage:` lines, top to bottom.
- **Fetching a ticket**, which the developer names or pastes: open its note, which its task line links, and the spec the note names. A criterion that asks for what the process has since replaced follows the process instead: say so in its Comments.
- **Progress**: append decisions and findings under `## Comments`, as `### YYYY-MM-DD — <topic>`.
- **Done**: once the PR merged and its run is reviewed, as AGENTS.md says, `merged.sh` marks the ticket done. It ticks the task line with `✅ <merge date>`, sets `status: done`, and writes the PR's counted size against the estimate in its Comments.
  - A PR without a ticket needs nothing.
  - A review ticket, which lands no PR, is done once the developer approves its fix tickets: tick its task line with `✅ <date>` and set `status: done`.
  - Never move done items to the archive yourself.
