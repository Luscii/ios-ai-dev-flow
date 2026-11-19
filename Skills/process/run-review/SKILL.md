---
name: run-review
description: Review how the flow went on a task's run and what its skills should have said, and log the findings the developer picks as needs-triage tickets where each fix belongs, a skill's with the change it proposes. Use when the developer says a PR merged (before dev merged), when a release's S12 completes, or for "review the run". A problem or a skill lesson mid-run needs only dev task note.
---

# Reviewing a Run

Review how the flow itself went on the run, what broke, needed a workaround or misled, and what the run taught that a skill should carry, so the next task starts from it, and log each finding the developer chooses where its fix lands. Its rules are in `Docs/development-process.md` ("The run's review").

Run it while the task's record exists: when the developer says the PR merged, before `./Scripts/dev merged` removes the worktree, and for a project's release once its S12 completes. It's never a gate: when the developer would rather skip it, run `dev merged`, which records the run as "not reviewed".

A project's release is its own task in the main checkout, reviewed for the same flow and skill findings: give each `dev task` command below its `--release <version>`, the note and the outcome included. dev-flow-work's own release is a chore in a worktree, reviewed at its merge as a ticket's is.

When `.dev/skills/run-review.md` exists, read it too: the project's own additions to this skill, such as a part of its process whose findings go to another backlog.

## 1. Note at once, during the run

The moment the flow breaks or needs a workaround, at any stage, note it, as AGENTS.md says, and so too a skill lesson: a skill that was wrong or stale, what you had to work out that a skill could have told you, or the developer's correction of how the project does something.

```bash
./Scripts/dev task note "<the command, what it printed or refused, and what you did instead>"
./Scripts/dev task note "<what the task needed or the developer corrected, in their words, and what the skill said or left out>"
```

A skill's change waits for this review, out of the task's PR. A rule the developer asks to have written down goes in the repository at once, as AGENTS.md says.

The task records its anomalies by itself: the checks, review runs and steps that didn't pass, the returns to S4 that fixed no finding, each reason given to pass a gate, and the agents' hook's denials in the worktree.

## 2. Read the run

```bash
./Scripts/dev task run-review                      # a ticket's, in its worktree
./Scripts/dev task run-review --release <version>  # a release's, once its S12 completes
```

It lists the run's notes and anomalies, oldest first. Add what this session saw of the run and didn't note, then sort each one:

- **A flow finding**: the flow broke, hung, or refused or denied what it should have let through; a message or a rule misled, or left you to guess; or it needed a workaround, a retry or a manual step that the flow should take itself.
- **A skill finding**, which a later task would need again:
  - a skill you followed was wrong or stale;
  - you had to work out what a skill could have told you, such as where something lives or which pattern the project follows;
  - the developer corrected how the project does something, and no skill carries it;
  - the task did a kind of work the project does often, and no skill covers it: a new skill.

  A skill that already said what was needed, but didn't load or wasn't followed, is a finding on its description, or on what points to it, with its content left as it is.
- **Not a finding**: a gate that caught the task's own mistake as designed, such as a failing test, a lint error or the reviewer's finding on the code; an escape used for the case its rule names, such as `--no-tests` for a change with nothing to test; and a lesson only this task needed, such as one screen's quirk or one bug's cause.
- **Already tracked**: an open ticket in the backlog it would go to covers it. It's no new ticket: when the developer chooses it, its evidence goes in that ticket's Comments.

## 3. Tell whose it is

- **dev-flow-work's**: the `dev` tool's commands and the scripts that run them, the git hooks and the agents' hook, the generic skills and `Docs/development-process.md`, which `.dev/framework` links, the AGENTS.md block `dev install` writes, and the templates.
- **The project's**: its `.dev/config.json` (its checks, risks, steps and size rules), its own step scripts, its notes in `.dev/` (`skills/`, `datasets.md`, `platforms.md`), the skills only it has, and its AGENTS.md outside the block.

A skill finding goes by who needs the lesson. One any project would need is dev-flow-work's, as a change to a generic skill, which carries no project's values, or a new one. One only this project needs is the project's, as a change to a skill only it has or to its `.dev/skills/<skill>.md` addition to a generic skill, or a new skill of its own.

## 4. Ask, only with findings

With no finding, ask nothing, and record what the review looked at (step 6). With findings, ask the developer which to log, as one question whose options are the findings, the flow's and the skills' together, the costliest first, each labelled flow or skill, saying what happened and whose backlog it goes to, with several answers allowed (Claude's `AskUserQuestion`, or the chat without one). A single finding is asked as log it or not. Past four, the same call asks a second question for the next four, and so on.

## 5. Log each one chosen

Write each finding chosen as a ticket with `status: needs-triage`, which no agent starts, in the folder of the backlog that owns it:

- **dev-flow-work's**: the folder `./Scripts/dev config frameworkVault` prints. It reads `DEV_FLOW_FRAMEWORK_VAULT` in the main checkout's `.dev/.env` when that has the line, even an empty one, and `~/.config/dev-flow/settings` otherwise. When it exits 1 naming the settings file, neither names a folder: ask the developer for the folder of dev-flow-work's notes, write `DEV_FLOW_FRAMEWORK_VAULT=<that folder>` there yourself, and write the ticket there. When it names `.dev/.env`, whose line names no folder, or this computer has no folder of dev-flow-work's notes, write it in the project's backlog, marked as dev-flow-work's.
- **The project's**: the folder `./Scripts/dev config vault` prints.

The note goes in that folder's `issues/`, named as its other tickets are, `<folder>-NN-<slug>.md` with the next number, `<folder>` being the folder's last component. A filename must be unique across the vault, since wikilinks resolve by name.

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

<The project and its task, the stage, the command and what it printed or refused, and the workaround. For a skill finding: what the task needed, what the skill said or left out, and what that cost, the developer's correction in their words included. For a dev-flow-work finding in the project's backlog: "dev-flow-work's, logged here since this computer names no folder for dev-flow-work's notes".>

## Evidence

- <the note or anomaly, as dev task run-review lists it>
- <the lines of the log or the output that show it, copied in, since the worktree's logs go with it>

## Comments
```

A skill finding's ticket adds, before `## Comments`, the change it proposes, in a few bullets:

```markdown
## Proposed change

- <the skill it touches, by its path, or "new skill: <name>", used for <what would trigger it>>
- <what it should say, one bullet per point>
```

It has no acceptance criteria or `estimate:` yet: the developer's triage gives them (`writing-tickets` skill). Its task line goes at the end of `## Tasks` in the folder's `<folder>-tasks.md`, with an id unique in the file and no priority, blocker or release group, which the triage gives too. A dev-flow-work finding in the project's backlog starts it with `Triage (dev-flow-work):`.

```
- [ ] Triage: <title> [[<note>]] 🆔 <id>
```

## 6. Record the outcome

```bash
./Scripts/dev task run-review --logged <note> [--logged <note>]...
./Scripts/dev task run-review --nothing-to-log --reason "<what it looked at, and why it logged none>"
```

Give each note its own `--logged`, by its whole path: each ticket written, and each one whose Comments took the evidence. A run's review is recorded once. For a task in a worktree, run `./Scripts/dev merged` next, which writes the outcome into the ticket's note, or for a chore into the main checkout's `.dev/approved.log`, and for dev-flow-work's release under its backlog's `Release:` line too; a project's release's record keeps its own.
