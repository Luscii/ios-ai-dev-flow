---
name: run-review
description: Review how the flow itself went on a task's run: read the notes taken at once and the anomalies the task recorded, tell dev-flow's problems from the project's own process's, ask the developer which findings to log, write each one chosen as a needs-triage ticket in the backlog that owns its fix, and record the outcome. Use when the developer says the PR merged, before merged.sh removes the worktree; when a release's S12 completes; the moment the flow breaks or needs a workaround midway, to note it; or when the developer says "review the run", "what went wrong with the flow", "log the flow's problems".
---

# Reviewing a Run

Every run of the flow ends with a short review of how the flow itself went: what broke, what needed a workaround, what misled. Each finding the developer chooses is logged where its fix lands, in dev-flow's backlog or the project's, so none is lost to a compaction, a new session or a forgotten chat. The rules behind it are in `Docs/development-process.md` ("The run's review").

The review reads the task's record, so it runs while the record is there: when the developer says the PR merged, before `./Scripts/merged.sh` removes the worktree and the task's state with it, and for a release once its S12 completes. It's never a gate: `merged.sh` records a run with no review as "not reviewed", with its notes and anomalies, and completes S10 either way. When the developer would rather skip the review, run `merged.sh`.

A release's run is its own task in the main checkout: give each `task.sh` command below its `--release <version>`, the note and the outcome included.

When `.dev/skills/run-review.md` exists, read it too: the project's own additions to this skill, such as a part of its process whose findings go to another backlog.

## 1. Note at once, during the run

The moment the flow breaks or needs a workaround, at any stage, note it on the task without waiting for the end:

```bash
./Scripts/task.sh note "<the command, what it printed or refused, and what you did instead>"
```

The note keeps its stage and time. What isn't noted is only what you remember at the end, and a compaction loses it. The task records the anomalies by itself: the checks, review runs and steps that didn't pass, the returns to S4 that fixed no finding, each reason given to pass a gate, and the agents' hook's denials in the worktree.

## 2. Read the run

```bash
./Scripts/task.sh run-review                      # a ticket's, in its worktree
./Scripts/task.sh run-review --release <version>  # a release's, once its S12 completes
```

It lists the run's notes and anomalies, oldest first. Add what this session saw of the run and didn't note. Then sort each one:

- **A finding**: the flow broke, hung, or refused or denied what it should have let through; a message or a rule misled, or left you to guess; or it needed a workaround, a retry or a manual step that the flow should take itself.
- **Not a finding**: a gate that caught the task's own mistake as designed, such as a failing test, a lint error or the reviewer's finding on the code, and an escape used for the case its rule names, such as `--no-tests` for a change with nothing to test.
- **Already tracked**: an open ticket in the backlog it would go to covers it. It's no new ticket: when the developer chooses it, its evidence goes in that ticket's Comments.

## 3. Tell whose it is

Each finding goes to the backlog of whoever owns its fix:

- **dev-flow's**: the `dev` tool's commands and the scripts that run them, the git hooks and the agents' hook, the generic skills and `Docs/development-process.md`, which `.dev/framework` links, the AGENTS.md block `dev install` writes, and the templates.
- **The project's**: its `.dev/config.json` (its checks, risks, steps and size rules), its own step scripts, its notes in `.dev/` (`skills/`, `datasets.md`, `platforms.md`), the skills only it has, and its AGENTS.md outside the block.

In dev-flow's own checkout, every finding is dev-flow's, logged in the backlog `./Scripts/config.sh vault` prints there.

## 4. Ask, only with findings

With no finding, ask nothing: record what the review looked at (step 6).

With findings, ask the developer which to log, as one question whose options are the findings, the costliest first, each saying what happened and whose backlog it goes to. Use the CLI's question tool with several answers allowed, such as Claude's `AskUserQuestion`, or the chat when it has none. A single finding is asked as log it or not. Past four findings, the same call asks a second question for the next four, and so on.

## 5. Log each one chosen

Write each finding the developer chose as a ticket in the backlog that owns it, with `status: needs-triage`, which no agent starts:

- **dev-flow's**: the folder `./Scripts/config.sh frameworkVault` prints. When it exits 1, this computer names none. Ask the developer for the folder of dev-flow's notes, write `DEV_FLOW_FRAMEWORK_VAULT=<that folder>` in `~/.config/dev-flow/settings` yourself, and write the ticket there. If this computer has no folder of dev-flow's notes, write the ticket in the project's backlog, marked as dev-flow's.
- **The project's**: the folder `./Scripts/config.sh vault` prints.

The note goes in that folder's `issues/`, named as its other tickets are, `<folder>-NN-<slug>.md` with the next number, where `<folder>` is the folder's last component. Filenames must be unique across the vault, since wikilinks resolve by name.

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

<The project and its task, the stage, the command and what it printed or refused, and the workaround. For a dev-flow finding in the project's backlog: "dev-flow's, logged here since this computer names no folder for dev-flow's notes".>

## Evidence

- <the note or anomaly, as task.sh run-review lists it>
- <the lines of the log or the output that show it, copied in, since the worktree's logs go with it>

## Comments
```

It has no acceptance criteria or `estimate:` yet: the developer's triage gives them (`writing-tickets` skill). Its task line goes at the end of `## Tasks` in the folder's `<folder>-tasks.md`, with no priority, blocker or release group, which triage gives it too:

```
- [ ] Triage: <title> [[<note>]] 🆔 <id>
```

The prefix is `Triage (dev-flow):` for a dev-flow finding in the project's backlog, and the id is unique in the file, like the backlog's other ids.

## 6. Record the outcome

```bash
./Scripts/task.sh run-review --logged <note> [--logged <note>]...
./Scripts/task.sh run-review --nothing-to-log --reason "<what it looked at, and why it logged none>"
```

Give each note its own `--logged`, by its whole path: each ticket written, and each one whose Comments took the evidence. A run's review is recorded once. For a ticket, run `./Scripts/merged.sh` next: it writes the outcome into the ticket's note, with a link to each note logged. A release's record keeps its own.
