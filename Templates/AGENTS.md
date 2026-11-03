## Development Process

Trunk-based: `main` is always releasable. The full rules and their reasons are in
`Docs/development-process.md`, with the dated decisions behind them in its History.
The hard rules:

- A new feature starts with the `grilling` skill, then a plan presented in the
  chat (never enter plan mode), then a spec (`writing-spec` skill), then tickets
  (`writing-tickets` skill), with the user approving the plan and the ticket
  breakdown. Bug fixes and chores skip this. A plan that changes what a screen
  shows is designed with the `ux-design` skill.
- Never commit to `main`. Work on a `<type>/<kebab-slug>` branch cut from
  `origin/main`, in your own worktree under `.worktrees/`, and land it through a PR.
  A subagent works in the worktree of the agent that started it. Don't stack
  branches: the next slice starts from `main` after the previous PR merges.
- Every time you create a worktree, run the `sync-worktrees` skill before anything
  else, or the worktree won't build. Then, for every ticket, connect to Xcode's
  MCP server and open the worktree's workspace (`validate-ui` skill, Previews
  first). Xcode serves a workspace only from a folder the user permitted, and
  `sudo xcrun mcp-server allow-folder <main checkout> --always` permits the
  repository once, every worktree under it included. When Xcode asks anyway, as
  on a new Mac or after its permissions are reset, push a notification, ask the
  user to run that command, and wait for it before `flow.sh start` or anything
  else.
- Agents only run locally, on the user's Mac. Never use cloud agents: no cloud
  sessions, no agents in GitHub Actions, and no `@codex` or `@claude` mentions.
- Every ticket works through the stages in `.dev/config.json` (S1–S10) with
  `./Scripts/flow.sh`. Start it once the worktree is ready: `flow.sh start --model
  <id> [--effort <level>] --context <ticket note> --context <spec>`, with your
  session's exact model and, when you can read it, its effort: Claude in the
  desktop app reads both from `get_session self`, Codex from its config, and
  neither from a settings file. With no way to read the effort, start without it
  and pass `--effort` to a later run once you know it. A chore with no ticket passes
  a short note of its why and what done looks like instead. Show the user the checklist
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
- User-facing work that spans more than one PR, or shouldn't ship in the next
  release, goes behind a `DevelopmentFlag` (`adding-feature-flag` skill). Launching
  a feature deletes its flag.
- A SwiftData schema change gets its own PR, and only after the user approves the
  model design.
- Before the PR, the other family reviews the work locally: `flow.sh` hands a risky
  task's design to it at S3, and the committed candidate, with its checks and
  captures, at S7. Ask the user any open question first. When the final gate (S8)
  passes, open the PR without waiting to be asked, with `./Scripts/publish.sh`
  (`opening-pr` skill), which every later push goes through too. Then stop: the
  user reviews the PR (S9), and only the user merges.
- Check a UI change in its previews first, rendered through Xcode's MCP server from
  the worktree's workspace, and go to the simulator only for what previews can't
  show (`validate-ui` skill). If previews are unavailable, say so and which
  simulator check stood in. A change is visual when anything a screen shows
  changes; when unsure, treat it as visual. Check its screenshots against the
  `ux-design` skill's audit checklist, keep them as the candidate's captures
  (`evidence.sh`), and once the PR is open, present them to the user in an Artifact
  that never goes on the PR.
- A simulator check's test data comes from a dataset (`validate-ui` skill). When a
  check needs rows no recipe has, the same PR adds or extends a recipe and lists it
  in `.dev/datasets.md`. Leave no hand-made rows.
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
  `PushNotification`). Codex has none and skips this. When a started task pauses
  for the user's answer in the chat, record it with `task.sh wait start --reason
  <what's asked>` before asking, and `task.sh wait end` once they answer, so the
  timings count it as waiting on them.
- When the user says a PR merged, record it (`task.sh stage S10 completed`), mark
  its ticket done in the vault (`writing-tickets` skill), close the worktree's
  workspace in Xcode (`XcodeCloseWorkspace`), run `./Scripts/clean-derived.sh` in
  its worktree, which deletes its DerivedData and simulators, remove the worktree
  and local branch, and end your reply by asking the user to run `/compact`. A release's
  validation and monitoring (S11–S12) have their own checklist (`task.sh --release`).

## Commands

Always use the project scripts instead of ad hoc build/test/format commands — they
invoke the pinned toolchain correctly. Each script runs one command of `Scripts/Tool`,
the project's thin package on dev-flow, which the script builds on first use:
`./Scripts/dev --help` lists the commands, and `./Scripts/dev doctor` checks this
checkout's setup against the framework version it pins.

```bash
{{commands}}
```

- Prefix any script with `DEBUG=1` for verbose output.
- Run `./Scripts/check.sh` before pushing: it is the local quality gate. Run every
  test before each push.
- Never build for or deploy to a real device unless the user explicitly asks.
