## Development Process

Trunk-based: `main` is always releasable. These are the hard rules; `Docs/development-process.md` has each one's details and reasons.

dev-flow-work has two flows. Implementing a ticket starts in the ticket's own worktree, with `flow.sh start` (Starting a ticket). Reviewing a peer's PR starts when the developer names a colleague's PR to review, with `peer-review.sh start <PR>` (Reviewing a peer's PR).

The developer switches DevFlow for a branch by typing `dev-flow on` or `dev-flow off`, and each prompt's context gives the state where the project uses the switch. The developer can append a local branch name to `on`, `off` or `status` and must name `main` or `master` to turn it off there. Where it's off, ignore this block, the flow's skills and its scripts, and work by the repository's own rules. `./Scripts/dev switch` prints a checkout's state, for a subagent or another worktree. Never change it yourself.

### Starting a ticket

- Start a new feature with the `grilling` skill, one question and one topic at a time in place of its rounds, then a plan in the chat (never plan mode), a spec (`writing-spec` skill) and tickets (`writing-tickets` skill). The developer approves the plan and the breakdown. Bug fixes and chores skip this.
- Never commit to `main`. Make each ticket's worktree with `./Scripts/wt.sh new <type>/<kebab-slug>`, cut from `origin/main` under `.worktrees/`, and land it through a PR.
- Work only in that worktree, and a subagent works in the worktree of the agent that started it.
- Don't stack branches: start the next slice from `main` once the previous PR merges.
- When `./Scripts/config.sh vault` finds no vault, ask the developer for the folder of the project's notes, and write `DEV_FLOW_VAULT=<folder>` in the main checkout's `.dev/.env`.
- Before starting a ticket's task, check what no script does:
  - the worktree is one `wt.sh new` made, on its branch `<type>/<kebab-slug>`, at `origin/main`'s head before any commit of its own, with the files the config syncs (`sync-worktrees` skill);
  - the ticket's note gives its `estimate:` in its frontmatter;
  - where the project's agents use Xcode's MCP server, Xcode permits the main checkout, the computer's one-time setup.
- Start the task: `<worktree>/Scripts/flow.sh start --model <id> [--effort <level>] --ticket <note's path> [--context <spec's path>]`.
  - Give the session's own exact model, and its effort when you can read it: Claude Code's `CLAUDE_EFFORT`, which the start reads, or Codex's config, never a settings file. Otherwise pass `--effort` to a later `flow.sh` once you know it.
  - A chore with no ticket passes `--no-ticket` and, as `--context`, a file outside the worktree with its why and what done looks like.
- Run `./Scripts/flow.sh` again after each step it stopped at, and first thing in a resumed session. Show the developer the checklist it prints at the start and after a run that moves the task on.
- A review ticket changes no code and runs without `flow.sh`:
  1. Work in a detached worktree at `origin/main`: `git worktree add --detach .worktrees/<slug> origin/main`.
  2. Write the findings in the ticket's Comments, with what the flow itself broke, since there's no task to note it on.
  3. Propose fix tickets for the developer's approval.
  4. Once they approve them, remove the worktree: `git worktree remove`.

### Working

**Every call**

- Name a worktree's file by an absolute path, by `git -C`, or after a `cd <absolute path> &&` of the call's own. Never rely on the directory an earlier call left: an edit meant for the worktree lands in the main checkout.
- Run a command that can take over about ten seconds as a background task where the CLI has one (Claude's `run_in_background`), and wait for its notification: `flow.sh`, an S5 check run alone, `install.sh`, `doctor.sh`, and an app's `merged.sh`.
- Never route around a hook's denial or a script's refusal: do what it names, or ask the developer.
- Change a task's records in `.dev/tasks/` only through `task.sh` and the flow's scripts.
- Run agents only locally: no cloud sessions, no agents in GitHub Actions, and no `@codex` or `@claude` mentions.

**The developer**

- Ask each decision that's the developer's as a question that stands on its own, with two to four options, the recommended first (Claude's `AskUserQuestion`). Ask up to four at once, as soon as you know them, and go on with what doesn't depend on the answers. A grilling stays one question and one topic at a time.
- Never hand the developer a command to run. A step that's theirs is a question, and on their yes you run it: a size past the limit, the repository's settings, a branch's removal, a release tag or a GitHub release.
- The developer steps in only to answer your questions, make their decisions, and review and merge the PR, besides a computer's one-time setup and `/compact` after a merge.
- In a `--reason` that records the developer's decision, give your account of what they said: the PR shows it for their check at the merge.
- While you wait on the developer, at a stop or for the PR's review (S9), push a notification if you have a push tool (Claude's `PushNotification`).
- Put a rule the developer gives in {{rules}}, or in dev-flow-work when it's the flow's, never in an agent's private memory.

**The task**

- Run every stage you own (design, implementation, fixes and UI validation) and every subagent you start on the session's own model and effort (Claude's Agent tool: leave `model` unset, and pass `effort`). Only reviews run on the config's reviewer.
- When the model or effort changes mid-task, by the developer's change or going on after a usage limit at their word, record it at once: `./Scripts/task.sh switch --model <id> [--effort <level>] --reason <why>`.
- When the flow breaks or needs a workaround, or you meet a skill gap (knowledge you lacked that a skill could carry, such as a correction of the developer's), note it on the task at once: `./Scripts/task.sh note "<what happened>"`.
- When the ticket's note changes in scope under a started task, have the task take it: `task.sh classify` takes it while S1 is active, and later a return does, `task.sh back S1 --reason <what changed>`, or `back S2` once S3 has a result. A change that keeps the scope needs nothing: every review reads the note at its path.

**Size**

- One ticket is one PR, estimated at 150–{{target}} added lines, and it can land up to {{limit}}, the hard limit. Over {{target}} before any code, or heading past {{limit}}, stop and propose a split.
- Every added line counts (`./Scripts/pr-size.sh`), tests and docs included, and a moved file counts only its edits. Never squeeze code to fit a number.
- Past the limit, only the developer approves. Ask them for a count with room for the review's fixes, and on their yes run `./Scripts/pr-size.sh --up-to <count> --reason <what they said>` in the worktree.

### Review and the PR

- Before the PR, the task's reviewer reviews locally: `flow.sh` hands it a risky task's design at S3 and the candidate at S7.
- The design review's findings block nothing. Revise the design by them before you build it, and record each revision: `task.sh design <file>`.
- Fix every Critical, High and Medium finding of the code review without waiting to be asked, unless the developer rejects or accepts it. Low ones wait, listed in the PR's report.
- Take a visual candidate's captures once no finding of its code review needs action, as `flow.sh` says. Record them with `task.sh captures`, and `flow.sh` has them reviewed.
- Before you leave a finding unfixed, of any severity, ask the developer, and record their answer: `task.sh decide <id> <accept|reject> --reason <what they said>`. They reject one that's wrong, and accept one that's right but not fixed here, such as one that belongs to another ticket.
- Before a fix that chooses between the product's behaviours, whatever the severity, ask the developer too. The reviewer puts such a choice in its questions, and `task.sh answer <review id> --reason <what they said>` records their answer.
- To fix, go back through S4–S7: `task.sh back S4 --reason <why>`. Take new captures of the screens the fix changes, once its code review is answered.
- Run at most two rounds of fixes on your own. When the third review still needs action, stop and show the developer what's left.
- Ask any open question first. Once the final gate (S8) passes, open the PR without waiting to be asked: `./Scripts/publish.sh` (`opening-pr` skill). Every later push goes through it too.
- Then stop: the developer reviews the PR (S9), and only they merge.
- A change the developer asks for at S9, exactly as asked, goes back with `task.sh back S4 --by developer --reason <what they said>`. For one asked for in the PR's comments, the reason is what they said in the chat. The checks run, a visual change gets new captures, and S7 passes without the reviewer.
- A change that goes further, such as a fix of what a PR review they asked for found, takes `task.sh back S4 --reason <why>` and a `targeted` recheck.
- Either return marks the PR a draft, which GitHub doesn't merge, and is refused when GitHub doesn't take the draft. {{ready}}

### Reviewing a peer's PR

- When the developer names a colleague's PR to review, follow the `reviewing-pr` skill. It runs no task, stage or reviewer.
- Make the PR's worktree with `./Scripts/peer-review.sh start <PR>`, detached at the PR's head, and change and push nothing there.
- Read the diff, the linked issue and the code around the change, against the project's vision and standards. When `start` says `ui.detect` matches the changes, build the PR and check each screen it changes in the simulator, with captures that stay on this computer.
- Show the developer each comment as it would read on GitHub, with its file and line, worded as their own: it names no flow, model or finding's id.
- Post only the comments they pick, as one review: `./Scripts/peer-review.sh post <PR> --comments <file>`. Never comment on a PR or review one any other way, and never approve or request changes: the verdict is the developer's.
- When the peer pushes again, run `peer-review.sh start <PR>` again, read only the commits it names, and tell the developer which comments they address.

### After the merge

- When the developer says a PR merged, review the run first (`run-review` skill), then run `./Scripts/merged.sh` in the worktree, and end your reply by asking the developer to run `/compact`.

### This project's files

- Never edit the generic skills, `Docs/development-process.md` or this block here. They're dev-flow-work's, which `dev install` links or writes, so a change to one is a dev-flow-work PR.
- Put the project's additions to a skill in `.dev/skills/<skill>.md`, and what several skills share in `.dev/datasets.md` and `.dev/platforms.md`.
- A skill only this project has is a folder in `.agents/skills`, linked from `.claude/skills` (`../../.agents/skills/<skill>`).
{{apple}}

## Commands

Use the project scripts, never ad hoc build, test or format commands: they run the pinned toolchain. Each runs a command of `Scripts/Tool`, the project's thin package on dev-flow-work. `./Scripts/dev --help` lists them, and `./Scripts/dev doctor` checks the setup.

```bash
{{commands}}
```

- Prefix any script with `DEBUG=1` for verbose output.
- The S5 checks, which `flow.sh` runs on the candidate's commit and whose results S8 reads: {{checks}}. `./Scripts/task.sh check <name>` runs one again.
- The flow runs the project's steps (`steps` in `.dev/config.json`) itself.
