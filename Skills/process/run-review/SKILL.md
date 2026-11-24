---
name: run-review
description: Review how the flow itself went on a task's run, and the skill gaps it showed, and log the findings and gaps the developer picks as needs-triage tickets where each fix belongs. Use when the developer says a PR merged (before merged.sh), after a release's S12, or for "review the run". A problem or a gap mid-run needs only task.sh note, and triaging the tickets it logs is writing-tickets'.
---

# Reviewing a Run

Review how the flow itself went on the run, and log each finding and skill gap the developer chooses where its fix lands:

- a finding is what broke, needed a workaround or misled;
- a skill gap is knowledge the session lacked that a skill could carry.

Its rules are in `Docs/development-process.md` ("The run's review").

When `.dev/skills/run-review.md` exists, read it too: the project's own additions to this skill, such as a part of its process whose findings go to another backlog.

## When to run it

Run it while the task's record exists:

- **A ticket's run**: when the developer says the PR merged, before `./Scripts/merged.sh` removes the worktree.
- **A release's run**: after its S12, completed or skipped. It's its own task in the main checkout: give each `task.sh` command below its `--release <version>`, the note and the outcome included.

It's never a gate. When the developer would rather skip it, run `merged.sh`, which records the run as "not reviewed".

## 1. Note at once, during the run

The moment the flow breaks or needs a workaround, or you meet a skill gap (step 2's signals), at any stage, note it, as AGENTS.md says, so a compaction or a resumed session doesn't lose it:

```bash
./Scripts/task.sh note "<the command, what it printed or refused, and what you did instead>"
./Scripts/task.sh note "<what you didn't know, how it showed, and the skill that could have said it>"
```

The task records its anomalies by itself:

- the checks, review runs and steps that didn't pass;
- the returns to S4 that fixed no finding, and each return the developer asked for;
- each change and each move of the ticket's note that the task took;
- each reason given to pass a gate;
- the agents' hook's denials in the worktree.

## 2. Read the run

```bash
./Scripts/task.sh run-review                      # a ticket's, in its worktree
./Scripts/task.sh run-review --release <version>  # a release's, after its S12, completed or skipped
```

Read the run from four places:

- **`task.sh run-review`** lists the run's notes and anomalies, oldest first, among them each return the developer asked for at S9 ("Back to S4, as the developer asked: …"). It also lists the findings the run leaves:
  - each one the developer accepted as right but not fixed here (`task.sh decide <id> accept`), with their reason;
  - each Low that reached the merge unfixed, of the code's review or the design's.
- **`./Scripts/task.sh status`** lists the reviewer's findings by id, each with what became of it.
- **The task's state**, the file `./Scripts/task.sh path` prints, holds the rest: each finding's `evidence`, `expected` and `remedy` under `findings`, or `designFindings` for a design review's. Read it, never write it.
- **This session**: add what it saw of the run and didn't note, the developer's corrections in the chat included.

Then sort each one:

- **A finding**: the flow broke, hung, or refused or denied what it should have let through; a message or a rule misled, or left you to guess; or it needed a workaround, a retry or a manual step that the flow should take itself.
- **A skill gap**: knowledge the session lacked that a skill could carry. One occurrence in the run is enough to propose it. Its signals, and where each one's evidence is:
  - a correction of the developer's, in the chat or as a change asked for at S9, that a skill could have said beforehand: the notes and the returns they asked for, in `task.sh run-review`;
  - a reviewer's finding that came from not knowing a convention of the project, not from a plain bug: the findings, in `task.sh status` and the state's `findings` and `designFindings`;
  - trial and error for something the project does routinely, such as several failed attempts or a long search for a command or a place: the notes;
  - a skill that was stale, wrong, incomplete, or not triggered when it should have been: the notes.
- **Not a finding**: a gate that caught the task's own mistake as designed, such as a failing test, a lint error or the reviewer's finding on the code, and an escape used for the case its rule names, such as `--no-tests` for a change with nothing to test. Such a mistake is no finding about the flow, but the knowledge it lacked can be a skill gap.
- **Already tracked**: an open ticket in the backlog it would go to covers it, a finding or a gap. It's no new ticket: when the developer chooses it, its evidence goes in that ticket's Comments.

## 3. Tell whose it is

A finding:

- **dev-flow-work's**: the `dev` tool's commands and the scripts that run them, the git hooks and the agents' hook, the generic skills and `Docs/development-process.md`, which `.dev/framework` links, the AGENTS.md block `dev install` writes, and the templates.
- **The project's**: its `.dev/config.json` (its checks, risks, steps and size rules), its own step scripts, its notes in `.dev/` (`skills/`, `datasets.md`, `platforms.md`), the skills only it has, and its AGENTS.md outside the block.

A skill gap, by the knowledge it lacked:

- **dev-flow-work's** when any project on the flow would hit it: a change to a generic skill, or a new generic skill.
- **The project's** when it's about the project's own code or conventions: an addition in its `.dev/skills/<skill>.md`, or a skill of its own.
- **A skill neither owns**, such as one installed on the computer from elsewhere: the project's, as a skill or a note of its own that carries what was lacking. Never edit the outside skill.

A dev-flow-work finding needs a real incident, since dev-flow-work adds a rule, a gate, a command or a key only for one (its AGENTS.md's Principles):

- Log a dev-flow-work finding only with the incident it met and what it cost, such as the time lost or the defect that reached a PR. A bypass no agent ran isn't an incident.
- A finding that only dev-flow-work's own work meets, such as its releases, its `Changes/` files or its suites, counts only when a project's run would meet it too.
- For one that no project's run would meet, offer the developer its smallest fix, or drop it. Never log a new gate for it.

## 4. Ask, only with findings or gaps

With no finding, no gap, no accepted finding and no Low left unfixed, ask nothing, and record what the review looked at (step 6).

Otherwise, ask the developer which to log, as one question with several answers allowed (Claude's `AskUserQuestion`, or the chat without one):

- Its options are the findings, the gaps, and each accepted finding and each Low left unfixed, which go to the project's backlog.
- The costliest comes first.
- Each option says what happened, whether it's a finding or a gap, and whose backlog it goes to.
- A single one is asked as log it or not.
- Past four, the same call asks a second question for the next four, and so on.

## 5. Log each one chosen

Write each finding and gap chosen as a ticket with `status: needs-triage`, which no agent starts.

**The folder** is that of the backlog that owns the fix:

- **dev-flow-work's**: the folder `./Scripts/config.sh frameworkVault` prints. It reads `DEV_FLOW_FRAMEWORK_VAULT` in the main checkout's `.dev/.env` when that has the line, even an empty one, and `~/.config/dev-flow/settings` otherwise.
  - When it exits 1 naming the settings file, neither names a folder. Ask the developer for the folder of dev-flow-work's notes, write `DEV_FLOW_FRAMEWORK_VAULT=<that folder>` in `~/.config/dev-flow/settings` yourself, and write the ticket there.
  - When it names `.dev/.env`, whose line names no folder, or this computer has no folder of dev-flow-work's notes, write the ticket in the project's backlog, marked as dev-flow-work's.
- **The project's**: the folder `./Scripts/config.sh vault` prints.

**The note** goes in that folder's `issues/`, named as its other tickets are: `<folder>-NN-<slug>.md` with the next number, `<folder>` being the folder's last component. A filename must be unique across the vault, since wikilinks resolve by name.

```markdown
---
date: YYYY-MM-DD
tags: [<folder>, issue]
type: task
status: needs-triage
source-project: <folder>
---

# <Title: what's wrong, as its fix would be named>

## What happened

<The project and its task, the stage, the command and what it printed or refused, and the workaround. For a gap: the knowledge the session lacked, and how it showed. For a dev-flow-work finding or gap in the project's backlog: "dev-flow-work's, logged here since this computer names no folder for dev-flow-work's notes".>

## The skill

<A gap's only: the skill to change, or the new skill to add, and where it lives; then in a few plain lines what it should say. No drafted edit: the triage writes the change.>

## Evidence

- <the note or anomaly, as task.sh run-review lists it, or the finding, with its evidence from the task's state>
- <the lines of the log or the output that show it, copied in, since the worktree's logs go with it>

## Comments
```

- The note has no acceptance criteria or `estimate:` yet: the developer's triage gives them (`writing-tickets` skill).
- Write each accepted finding and each Low left unfixed that they picked as such a ticket too, in the project's backlog. Its What happened gives the finding as the task's state holds it: its severity, location, evidence, expectation and remedy, the review that raised it, and for an accepted one the developer's reason.

**The task line** goes at the end of `## Tasks` in the folder's `<folder>-tasks.md`:

```
- [ ] Triage: <title> [[<note>]] 🆔 <id>
```

- Its id is unique in the file.
- It has no priority, blocker or release group: the triage gives them too.
- A dev-flow-work finding or gap in the project's backlog starts it with `Triage (dev-flow-work):`.

## 6. Record the outcome

```bash
./Scripts/task.sh run-review --logged <note> [--logged <note>]...
./Scripts/task.sh run-review --nothing-to-log --reason "<what it looked at, and why it logged none>"
# A release's run, from the main checkout: add --release <version> to either
```

- Give each note its own `--logged`, by its whole path: each ticket written, and each one whose Comments took the evidence.
- Record the review once, when the run is over, the PR merged or a release's S12 ended: an outcome recorded mid-run would stand over what came after.
- For a ticket, run `./Scripts/merged.sh` next, which writes the outcome into the ticket's note. A release's record keeps its own.

## For whoever edits this skill

The `writing-tickets` skill's Triaging and Combining sections read step 5's form and its kinds: change them together.
