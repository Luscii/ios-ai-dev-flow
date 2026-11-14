## Development Process

Trunk-based: `main` is always releasable. The full rules and their reasons are in
`Docs/development-process.md`, with the dated decisions behind them in its History.
The hard rules:

- No rule lives in an agent's private memory, which no other agent, model family
  or computer reads: a rule the developer gives goes into the repository, in
  AGENTS.md, a skill or a script, or into dev-flow when it's the flow's.
- A new feature starts with the `grilling` skill, asking one question at a time
  and one topic at a time in place of the skill's rounds, then a plan presented in the
  chat (never enter plan mode), then a spec (`writing-spec` skill), then tickets
  (`writing-tickets` skill), with the developer approving the plan and the ticket
  breakdown. Bug fixes and chores skip this.
- Never commit to `main`. Make each ticket's worktree with `./Scripts/wt.sh new
  <type>/<kebab-slug>`, which cuts the branch from `origin/main` under `.worktrees/`
  and sets the worktree up, and land it through a PR; `flow.sh start` refuses
  the main checkout, and another branch name or base. A subagent works in the worktree of the agent that started it. Don't stack
  branches: the next slice starts from `main` after the previous PR merges.
- The vault, with the specs and tickets, is each clone's: `DEV_FLOW_VAULT=<the
  folder of the project's notes>` in the main checkout's `.dev/.env`, which git
  ignores and every worktree reads. `./Scripts/config.sh vault` prints it. When it's
  missing, ask the developer for the folder, then write the line.
- Agents only run locally, on the developer's computer. Never use cloud agents: no cloud
  sessions, no agents in GitHub Actions, and no `@codex` or `@claude` mentions.
- Every ticket works through the stages in `.dev/config.json` (S1–S10) with
  `./Scripts/flow.sh`. Start it once the worktree is ready: `flow.sh start --model
  <id> [--effort <level>] --ticket <note's path> [--context <spec's path>]`, with your
  session's exact model and, when you can read it, its effort: Claude Code gives
  its effort in `CLAUDE_EFFORT`, which the start reads when `--effort` isn't given,
  Codex reads both from its config, and neither comes from a settings file. With no way to read the effort, start without it
  and pass `--effort` to a later run once you know it. The start refuses a ticket whose
  note isn't `status: ready-for-agent` or gives no `estimate:`. A chore with no ticket passes
  `--no-ticket` and a short note of its why and what done looks like, in a file outside the
  worktree that every review reads, as `--context`. A start
  no agents' hook saw is refused with exit 2: run it again by its script's path, with its
  options as plain words, and if that's refused too, ask the developer, and pass `--no-hook
  --reason <what they said>` only on their word. Show the developer the checklist
  it prints at the start and after a run that moves the task on, and run `flow.sh`
  again once the step it stopped at is done: any other `task.sh` change prints one
  line of what it recorded. A resumed session runs `flow.sh` in the worktree
  and goes on from its checklist.
- Ask the developer each decision that's theirs as a question with two to four
  options, the recommended first (Claude's `AskUserQuestion`), that stands on its
  own, since the dialog may hide the chat.
- The developer steps in only to answer your questions, make their decisions, and
  review and merge the PR at the end, besides a computer's one-time setup and
  `/compact` after a merge. Never hand them a command to run. A step that's theirs,
  a size past the limit, the repository's settings, a branch's removal or a release,
  is a question, and on their yes run it yourself with `./Scripts/approved.sh --reason
  "<their words>" -- <step>`, which records their words and runs only those steps. A
  subagent hands such a step back to the session.
- Address a worktree by absolute paths and `git -C`, never by a leading `cd` in a
  call that changes files: a shell's directory may not carry over to the next call.
  Write a commit message of several lines to a file in the session's scratchpad and
  commit it with `git commit -F <file>`: the agents' hook doesn't read `$'…'` quotes,
  and denies a git call beside them.
- A task's records in `.dev/tasks/` change only through `task.sh` and the flow's
  scripts: never write them by hand, which the agents' hook denies.
- A review ticket changes no code and runs without `flow.sh`: it works in a
  detached worktree at `origin/main`, records its findings in the ticket's
  Comments, and proposes fix tickets for the developer's approval.
- Design, implementation, fixes, and UI validation run on the session's own model
  and effort, and so does every subagent you start (Claude's Agent tool: leave
  `model` unset and pass the session's `effort` when you know it). Only reviews run
  on the reviewer `.dev/config.json` sets, of another family unless its reason
  says why the session's own. A task keeps the
  settings it started with until the session's model or effort changes in the
  middle of it, the developer's own change or one after a usage limit they said
  to go on from: record that at once with `./Scripts/task.sh switch --model <id>
  [--effort <level>] --reason <why>`.
- A PR's size counts only added lines of logic and infrastructure: hand-written
  Swift, scripts, build and tool config, and the development process. Tests, demo
  fixtures, generated files, localizations, other docs, assets, and deleted lines
  don't count. One ticket is one PR, estimated at 150–{{target}} counted lines, combining
  work in the same area rather than leaving small tickets small. A PR can land up
  to {{limit}}, the hard limit. Over {{target}} before any code, or heading past {{limit}}, stop and
  propose a split. Don't squeeze code to fit a number. Past the limit, only the
  developer approves the size: ask them, and on their yes run `./Scripts/approved.sh
  --reason "<their words>" -- PR_SIZE_OVERRIDE="<their words>" ./Scripts/pr-size.sh` in
  the worktree, which the task records, and its checks and pushes pass up to that count.
  The agents' hook denies the variable in a command of your own.
- The generic skills and `Docs/development-process.md` are dev-flow's, linked by
  `dev install` through `.dev/framework`: never edit them here, since a change to
  one is a dev-flow PR. This project's own specifics for a skill go in
  `.dev/skills/<skill>.md`, which the skill reads with itself, and those several
  skills share in `.dev/datasets.md` and `.dev/platforms.md`. A skill only this
  project has stays a folder of its own in `.agents/skills`, with a link to it in
  `.claude/skills` (`../../.agents/skills/<skill>`), so both agents read it.
{{apple}}
- Before the PR, the reviewer reviews the work locally: `flow.sh` hands a risky
  task's design to it at S3, and the committed candidate, with its checks and
  captures, at S7. Ask the developer any open question first. When the final gate (S8)
  passes, open the PR without waiting to be asked, with `./Scripts/publish.sh`
  (`opening-pr` skill), which every later push goes through too. Then stop: the
  developer reviews the PR (S9), and only the developer merges.
- When you're asked to review a PR, work in the PR's own worktree, read its
  `.dev/review/<PR number>/` first, check the diff against the project's vision and
  a visual change against its design guidelines, change nothing, push nothing, and
  post your findings as comments on the PR.
- Fix the local review's findings without waiting to be asked: Critical and High
  always, Medium unless the developer accepts its risk. Low ones wait, listed in the
  report. Ask the developer before rejecting a finding, accepting a risk, or a fix
  beyond the ticket, and record the answer (`task.sh decide`, and `task.sh decide extend`
  with no finding's id for a fix beyond the ticket that no finding names). Ask them too, whatever
  the finding's severity, before a fix that is a choice between behaviours of the
  product, with accepting its risk as one of the options: the fix they choose goes in
  the return's `--reason`, and in a file the recheck reads (`flow.sh --context`). A
  fix goes back through S4–S7 (`task.sh back S4`) as a new candidate the reviewer
  rechecks, with new captures if it changes what a screen shows. Run at most two
  rounds of fixes on your own: if the third review still needs action, stop and
  show the developer what's left.
- A change the developer asks for at S9 that is exactly what they asked goes back with
  `task.sh back S4 --by developer --reason <what they asked>`: it runs the checks and
  gets new captures if visual, and its candidate passes S7 without the reviewer,
  since the developer reviews it again on the same PR. A change that goes further takes
  `task.sh back S4 --reason <why>` and a `targeted` recheck.
- When you're waiting on the developer, for a decision `flow.sh` stopped on or a PR to
  review (S9), push a notification to their phone if you have a push tool (Claude's
  `PushNotification`). Codex has none and skips this. `flow.sh` records the wait
  at a stop for the developer's answer, and the command that records it ends the wait.
  When a started task otherwise pauses for the developer's answer in the chat, record it
  with `task.sh wait start --reason <what's asked>` before asking, and `task.sh
  wait end` once they answer, so the timings count it as waiting on them.
- When the flow breaks or needs a workaround, at any stage, note it on the task at
  once, for the run's review: `./Scripts/task.sh note "<what happened>"`.
- When the developer says a PR merged, review the run first (`run-review` skill),
  while its record is in the worktree: ask the developer which findings to log
  only when there are some, and record the outcome with `task.sh run-review`. It's
  never a gate: `merged.sh` records a run without it as "not reviewed". Then run
  `./Scripts/merged.sh` in its worktree. It checks the merge on GitHub and
  `origin/main` first, then records S10 with the after-merge step, marks the
  ticket done in the vault, with its counted size against its estimate, and
  removes the worktree and local branch. Then it pulls `main` in the main
  checkout when it has `main` checked out, and runs the main checkout's
  `install.sh` after a merge that changed `Scripts/Tool/Package.swift`, or names
  the commands to run when it can't pull. End your reply by asking the developer
  to run `/compact`. A release's validation and monitoring (S11–S12) have their
  own checklist (`task.sh --release`), and its run is reviewed the same way once
  S12 completes.

## Commands

Always use the project scripts instead of ad hoc build, test or format commands:
they invoke the pinned toolchain correctly. Each script runs one command of `Scripts/Tool`,
the project's thin package on dev-flow, which the script builds on first use:
`./Scripts/dev --help` lists the commands, and `./Scripts/dev doctor` checks this
checkout's setup against the framework version it pins.

```bash
{{commands}}
```

- Prefix any script with `DEBUG=1` for verbose output.
- The checks `.dev/config.json` names are the candidate's gate (S5), which `flow.sh`
  runs on its commit, and whose results S8 reads: {{checks}}. `./Scripts/task.sh check <name>` runs one again.
- The flow is the same in every project; this project's own scripts are its steps
  under `steps` in `.dev/config.json`: `check` (S5, whose results S8 reads), only there,
  and, there or as `Scripts/<step>.sh` by convention, `verify-ui` (S6, run by `task.sh candidate` for a visual candidate, with
  its captures taken in), `idle` (in a worktree, once a candidate is recorded and at each
  stop of `flow.sh` for the developer, not at a `task.sh wait start`, when the project has
  it), `after-merge` (S10), `validate-release` (S11) and `deploy`
  (S12). A step this project skips says why, and the reviewer sees it. `./Scripts/dev
  deploy` runs the deploy step only when the developer asks for a deploy, never on its own.
