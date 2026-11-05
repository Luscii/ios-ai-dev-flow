## Development Process

Trunk-based: `main` is always releasable. The full rules and their reasons are in
`Docs/development-process.md`, with the dated decisions behind them in its History.
The hard rules:

- A new feature starts with the `grilling` skill, then a plan presented in the
  chat (never enter plan mode), then a spec (`writing-spec` skill), then tickets
  (`writing-tickets` skill), with the user approving the plan and the ticket
  breakdown. Bug fixes and chores skip this. A plan that changes what a screen
  shows is designed with the `ux-design` skill.
- Never commit to `main`. Make each ticket's worktree with `./Scripts/wt.sh new
  <type>/<kebab-slug>`, which cuts the branch from `origin/main` under `.worktrees/`
  and sets the worktree up, and land it through a PR; `flow.sh start` refuses
  another branch name or base. A subagent works in the worktree of the agent that started it. Don't stack
  branches: the next slice starts from `main` after the previous PR merges.
- Agents only run locally, on the user's Mac. Never use cloud agents: no cloud
  sessions, no agents in GitHub Actions, and no `@codex` or `@claude` mentions.
- Every ticket works through the stages in `.dev/config.json` (S1–S10) with
  `./Scripts/flow.sh`. Start it once the worktree is ready: `flow.sh start --model
  <id> [--effort <level>] --ticket <note> --context <spec>`, with your
  session's exact model and, when you can read it, its effort: Claude in the
  desktop app reads both from `get_session self`, Codex from its config, and
  neither from a settings file. With no way to read the effort, start without it
  and pass `--effort` to a later run once you know it. A chore with no ticket passes
  `--no-ticket` and a short note of its why and what done looks like as `--context`. Show the user the checklist
  it prints at the start and whenever a stage changes, and run `flow.sh` again once
  the step it stopped at is done. A resumed session runs `flow.sh` in the worktree
  and goes on from its checklist.
- Design, implementation, fixes, and UI validation run on the session's own model
  and effort, and so does every subagent you start (Claude's Agent tool: leave
  `model` unset and pass the session's `effort` when you know it). Only reviews run
  on the other family, with the reviewer `.dev/config.json` sets. A task keeps the
  settings it started with.
- A PR's size counts only added lines of logic and infrastructure: hand-written
  Swift, scripts, build and tool config, and the development process. Tests, demo
  fixtures, generated files, localizations, other docs, assets, and deleted lines
  don't count. One ticket is one PR, estimated at 150–300 counted lines, combining
  work in the same area rather than leaving small tickets small. A PR can land up
  to 500, the hard limit. Over 300 before any code, or heading past 500, stop and
  propose a split. Don't squeeze code to fit a number, and never set
  `PR_SIZE_OVERRIDE` without the user's explicit approval in chat.
- The generic skills and `Docs/development-process.md` are dev-flow's, linked by
  `dev install` through `.dev/framework`: never edit them here, since a change to
  one is a dev-flow PR. This project's own specifics for a skill go in
  `.dev/skills/<skill>.md`, which the skill reads with itself, and those several
  skills share in `.dev/datasets.md` and `.dev/platforms.md`. A skill only this
  project has stays a folder of its own in `.agents/skills`.
{{apple}}
- Before the PR, the other family reviews the work locally: `flow.sh` hands a risky
  task's design to it at S3, and the committed candidate, with its checks and
  captures, at S7. Ask the user any open question first. When the final gate (S8)
  passes, open the PR without waiting to be asked, with `./Scripts/publish.sh`
  (`opening-pr` skill), which every later push goes through too. Then stop: the
  user reviews the PR (S9), and only the user merges.
- When you're asked to review a PR, work in the PR's own worktree, read its
  `.dev/review/<PR number>/` first, check the diff against the project's vision and
  a visual change against the Human Interface Guidelines, change nothing, push
  nothing, and post your findings as comments on the PR.
- Fix the local review's findings without waiting to be asked: Critical and High
  always, Medium unless the user accepts its risk. Low ones wait, listed in the
  report. Ask the user before rejecting a finding, accepting a risk, or a fix
  beyond the ticket, and record the answer (`task.sh decide`). A fix goes back
  through S4–S7 (`task.sh back S4`) as a new candidate the reviewer rechecks, with
  new captures if it changes what a screen shows. Run at most two rounds of fixes
  on your own: if the third review still needs action, stop and show the user
  what's left.
- A change the user asks for at S9 that is exactly what they asked goes back with
  `task.sh back S4 --by javier --reason <what they asked>`: it runs the checks and
  gets new captures if visual, and its candidate passes S7 without the reviewer,
  since the user reviews it again on the same PR. A change that goes further takes
  `task.sh back S4 --reason <why>` and a `targeted` recheck.
- When you're waiting on the user, for a decision `flow.sh` stopped on or a PR to
  review (S9), push a notification to their phone if you have a push tool (Claude's
  `PushNotification`). Codex has none and skips this. `flow.sh` records the wait
  at a stop for the user's answer, and the command that records it ends the wait.
  When a started task otherwise pauses for the user's answer in the chat, record it
  with `task.sh wait start --reason <what's asked>` before asking, and `task.sh
  wait end` once they answer, so the timings count it as waiting on them.
- When the user says a PR merged, run `./Scripts/merged.sh` in its worktree. It
  checks the merge on GitHub and `origin/main` first, then records S10 with the
  after-merge step, marks the ticket done in the vault, with its counted size
  against its estimate, and removes the worktree and local branch. End your reply
  by asking the user to run `/compact`. A release's validation and monitoring
  (S11–S12) have their own checklist (`task.sh --release`).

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
- Before pushing, run the checks `.dev/config.json` names, which the candidate's
  gate (S5) runs on the commit: {{checks}}.
- The flow is the same in every project; this project's own scripts are its steps
  under `steps` in `.dev/config.json`, or `Scripts/<step>.sh` by convention: `check`
  (S5, S8), `verify-ui` (S6, run by `task.sh candidate` for a visual candidate, with
  its captures taken in), `after-merge` (S10), `validate-release` (S11) and `deploy`
  (S12). A step this project skips says why, and the reviewer sees it. `./Scripts/dev
  deploy` runs the deploy step only when the user asks for a deploy, never on its own.
