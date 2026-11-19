## Development Process

Trunk-based: `main` is always releasable. These are the hard rules; `Docs/development-process.md` has each one's details and reasons.

### Starting a ticket

- Put a rule the developer gives in the repository (AGENTS.md, a skill or a script), or in dev-flow-work when it's the flow's, never in an agent's private memory.
- A new feature starts with the `grilling` skill, one question and one topic at a time in place of its rounds, then a plan in the chat (never plan mode), a spec (`writing-spec` skill) and tickets (`writing-tickets` skill). The developer approves the plan and the breakdown. Bug fixes and chores skip this.
- Never commit to `main`. Each ticket gets a worktree from `./Scripts/dev wt new <type>/<kebab-slug>`, cut from `origin/main` under `.worktrees/`, and lands through a PR. Work only there: only a release's task runs in the main checkout, and a subagent works in the worktree of the agent that started it. Don't stack branches: the next slice starts from `main` once the previous PR merges.
- When `./Scripts/dev config vault` finds no vault, ask the developer for the folder of the project's notes, and write `DEV_FLOW_VAULT=<folder>` in the main checkout's `.dev/.env`.
- Once the worktree is ready, start the task: `./Scripts/dev flow start --model <id> [--effort <level>] --ticket <note's path> [--context <spec's path>]`, with the session's exact model and its effort when you can read it (Claude Code's `CLAUDE_EFFORT`, which the start reads, or Codex's config, never a settings file); otherwise pass `--effort` to a later `dev flow` once you know it. A chore with no ticket passes `--no-ticket` and, as `--context`, a file outside the worktree with its why and what done looks like.
- A start refused because no agents' hook saw it: do what its message says, and pass `--no-hook --reason <what the developer said>` only on their word.
- Show the developer the checklist `dev flow` prints at the start and after a run that moves the task on. Run `./Scripts/dev flow` again after each step it stopped at, and first thing in a resumed session.
- A review ticket changes no code and runs without `dev flow`: work in a detached worktree at `origin/main`, write the findings in the ticket's Comments, and propose fix tickets for the developer's approval.

### Working

- Every stage you own, design, implementation, fixes and UI validation, and every subagent you start run on the session's own model and effort (Claude's Agent tool: leave `model` unset, and pass `effort`). Only reviews run on the config's reviewer. When the model or effort changes mid-task, by the developer's change or going on after a usage limit at their word, record it at once: `./Scripts/dev task switch --model <id> [--effort <level>] --reason <why>`.
- Ask each decision that's the developer's as one question that stands on its own, with two to four options, the recommended first (Claude's `AskUserQuestion`), one decision at a time.
- The developer steps in only to answer your questions, make their decisions, and review and merge the PR, besides a computer's one-time setup and `/compact` after a merge. Never hand them a command to run: a step that's theirs, such as a size past the limit, the repository's settings, a branch's removal, a GitHub release or a deploy, is a question, and on their yes run it with `./Scripts/dev approved --reason "<their words>" -- <step>`.
- A `--reason` that records the developer's words quotes them exactly, from the turn they gave them in: a part of a message they typed, an option they picked or a note they added. The agents' hook denies one it finds in none of them, for `dev approved`, with its `PR_SIZE_OVERRIDE`, and for `dev task`'s `abandon`, `answer`, `approve`, `decide`, a stage's skip and a release's S12 completion: ask them again, never paraphrase. A subagent hands such a call back to the session.
- A task the developer drops before its PR merges is abandoned on their word: `./Scripts/dev task abandon --reason <their words>` in its worktree removes the worktree and its local branch, and leaves their words on the ticket, which stays ready. It refuses a PR that's open and a branch on `origin`, theirs to remove first.
- When a started task pauses for the developer's answer outside a `dev flow` stop, run `./Scripts/dev task wait start --reason <what's asked>` before asking, and `dev task wait end` once they answer. While you wait on them, at a stop or for the PR's review (S9), push a notification if you have a push tool (Claude's `PushNotification`).
- Address a worktree by absolute paths and `git -C`, never by a leading `cd` in a call that changes files. Commit a message of several lines from a file in the session's scratchpad, `git commit -F <file>`: the agents' hook can't read `$'…'` quotes.
- Run a command that can take over about ten seconds as a background task where the CLI has one (Claude's `run_in_background`), and wait for its notification: `dev flow`, an S5 check run alone, `dev install`, `dev doctor`, and an app's `dev merged` and `dev task abandon`.
- Never route around a hook's denial or a script's refusal: do what it names, or ask the developer. A task's records in `.dev/tasks/` change only through `dev task` and the flow's scripts.
- Note on the task at once, `./Scripts/dev task note "<what happened>"`, when the flow breaks or needs a workaround, and when you learn what a skill should say: a skill that was wrong or silent, or the developer's correction of how the project does something. The run's review proposes the skill's change, so leave it out of the task's PR, unless the developer asks to have a rule written down, which goes in the repository at once.
- Agents only run locally: no cloud sessions, no agents in GitHub Actions, and no `@codex` or `@claude` mentions.
- One ticket is one PR, estimated at 150–{{target}} counted lines, and it can land up to {{limit}}, the hard limit. Over {{target}} before any code, or heading past {{limit}}, stop and propose a split. Only added lines of logic and infrastructure count (`./Scripts/dev pr-size`), never tests, fixtures, generated files or other docs. Never squeeze code to fit a number. Past the limit, only the developer approves: ask them for a count with room for the review's fixes, and on their yes run `./Scripts/dev approved --reason "<their words>" -- PR_SIZE_OVERRIDE="<their words>" ./Scripts/dev pr-size --up-to <count>` in the worktree.

### Review and the PR

- Before the PR, the task's reviewer reviews locally: `dev flow` hands it a risky task's design at S3 and the candidate at S7. Fix its findings without waiting to be asked: Critical and High always, Medium unless the developer accepts its risk. Low ones wait, listed in the PR's report.
- Ask the developer first, and record their answer with `dev task decide`, before you reject a finding, accept a risk, or fix beyond the ticket, with `dev task decide extend` and no finding's id for a fix that no finding names. Whatever the severity, ask too before a fix that chooses between the product's behaviours, with its remedies as the options, and accepting the risk too for a Medium finding, and put their choice in the return's `--reason` and in a file the recheck reads (`dev flow --context <file>`).
- A fix goes back through S4–S7 (`dev task back S4 --reason <why>`), with new captures when a screen changes, and a design's revision through S2–S3 (`dev task back S2 --reason <why>`), while its finding keeps S3 active. Run at most two rounds of fixes on your own: if the third review still needs action, stop and show the developer what's left.
- Ask any open question first. Once the final gate (S8) passes, open the PR without waiting to be asked: `./Scripts/dev publish` (`opening-pr` skill), which every later push goes through too. Then stop: the developer reviews the PR (S9), and only the developer merges.
- A change the developer asks for at S9 goes back as any other after the PR opens: `dev task back S4 --reason <what they asked, or why>`. The checks run, a visual change gets new captures, and the reviewer rechecks the changes since the last candidate it reviewed, each such change a round of fixes. The return marks the PR a draft, which GitHub doesn't merge, and is refused while GitHub can't be reached; where GitHub takes no draft, it goes on and warns that the PR can merge until the next publish: tell the developer. {{ready}}
- Asked to review an open PR: work in its worktree, read its `.dev/review/<PR number>/` first, check the diff against the project's vision and a visual change against its design guidelines, change and push nothing, and {{findings}}.

### After the merge

- When the developer says a PR merged, review the run first, the flow's problems and the skills' lessons (`run-review` skill), then run `./Scripts/dev merged` in the worktree, and end your reply by asking the developer to run `/compact`.
- A release has its own S11–S12 checklist (`dev task start --release <version>`): S12 completes on the developer's words (`dev task stage S12 completed --release <version> --reason <their words>`), and the run is reviewed once it does.

### This project's files

- The generic skills, `Docs/development-process.md` and this block are dev-flow-work's, which `dev install` links or writes: never edit them here, since a change to one is a dev-flow-work PR. The project's additions to a skill go in `.dev/skills/<skill>.md`, and what several skills share in `.dev/datasets.md` and `.dev/platforms.md`. A skill only this project has is a folder in `.agents/skills`, linked from `.claude/skills` (`../../.agents/skills/<skill>`).
{{apple}}

## Commands

Use the project's commands, never ad hoc build, test or format commands: they run the pinned toolchain. Each is a command of `Scripts/Tool`, the project's thin package on dev-flow-work, which its bootstrap runs as `./Scripts/dev <command>`, the same in every layout. `./Scripts/dev --help` lists them, and `./Scripts/dev doctor` checks the setup.

```bash
{{commands}}
```

- Prefix any command with `DEBUG=1` for verbose output.
- The S5 checks, which `dev flow` runs on the candidate's commit and whose results S8 reads: {{checks}}. `./Scripts/dev task check <name>` runs one again.
- The flow runs the project's steps (`steps` in `.dev/config.json`) itself, but for a deploy, which is the developer's: on their yes, run `./Scripts/dev approved --reason "<their words>" -- ./Scripts/dev deploy --release <version>` in the main checkout, which ships only the commit the release's S11 validated. The agents' hook denies the deploy step run any other way.
