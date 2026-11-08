Kind: minor

- The `run-review` skill, in the process set, reviews a run of the flow from its notes and anomalies. It tells dev-flow's problems from those of the project's own process, asks the developer which to log only when there are findings, and writes each one chosen as a `needs-triage` ticket in the backlog that owns its fix:
  - dev-flow's, the folder `config.sh frameworkVault` prints;
  - or the project's. A dev-flow finding goes there too when the computer names no folder for dev-flow's notes, marked as dev-flow's.

  It then records the outcome with `task.sh run-review`.
- `writing-tickets` has the `needs-triage` status. No agent starts such a ticket: its task line reads `Triage:`, and the frontier skips it. The developer triages it into `ready-for-agent`, with its criteria and estimate, or drops it.
- The process doc's "The run's review", the AGENTS.md block, `opening-pr` and the flow page give the rules:
  - the agent notes a flow problem at once with `task.sh note`;
  - it reviews the run before `merged.sh` when the developer says a PR merged, and a release's run once its S12 completes;
  - it asks only with findings;
  - the review never holds up the merge's record.
- `task.sh run-review` refuses a value given without its own `--logged`, so no logged ticket goes unrecorded. Its help, its hint and its errors say to give one for each note.
- Migration: none. Run `./Scripts/dev install` after the bump, for the skill's links and the AGENTS.md block.

## History

- **2026-11-07**: a review of each run of the flow, at the developer's request: "I want a step in the dev flow where it checks the process that just run and identifies bugs and improvements and asks the developer if they want to log it. Maybe after the last step or if something in the flow breaks in the middle of it." The rollout of 3.1.0 to six projects kept running into the flow's own problems, each found and logged by hand, or not at all. The developer chose, one question at a time:
  - **Notes at the moment, the review at the end** ("Note at once, review at the end"). Rejected: only at the end, when a workaround midway is only what the agent remembers; and only when the flow breaks.
  - **Scope**: dev-flow's problems and the project's own process's, each logged where it's fixed ("The flow's and the project's").
  - **Never a gate** ("Recorded, but never blocks"): the review runs before `merged.sh` removes the worktree, the task records its outcome, and a merge without one is "not reviewed". Rejected: a gate at the merge, which would make each merge wait on the developer's answer.
  - **dev-flow's backlog, named once per computer**, in a user-level settings file ("One setting per computer"). Rejected: a line in each project's `.dev/.env`; and always the project's backlog, with the developer moving findings by hand.
  - **A ticket with the new status `needs-triage`** ("Ticket with status needs-triage"). Rejected: a task line alone, too thin for the evidence; and a ticket ready for an agent, whose scope still needs the developer.
  - **The session's agent as the reviewer** ("The session's agent"), since it worked the task and saw its workarounds. Rejected: the task's reviewer, a paid run per merge that never saw them.
  - **Anomalies the task records by itself** ("Failures, exceptions and hook denials"), with all eight gate escapes among them ("All eight").
  - **No question on a clean run**, one line recorded ("No question, one line recorded").
  - **A release's run, reviewed when its S12 completes** ("Yes, when S12 completes"). It's printed and kept on the release's record, since a release has no ticket note ("Printed, kept on its record"). It has no hook denials, since a release runs in the main checkout ("Leave releases out").
  - **An unreviewed run's notes and anomalies** go in the ticket's note, under "not reviewed" ("Yes, under 'not reviewed'").
  - **The version**: 3.2.0, right after the rollout ("3.2.0, right after the rollout").
