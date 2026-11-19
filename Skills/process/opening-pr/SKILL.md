---
name: opening-pr
description: Take a ticket's finished work through the flow's stages to an open PR (checks, captures, candidate, local review and fixes, publish.sh), then stop for the developer's review. Use when the work is done, for "open a PR", "ship it", "push this", "send it for review", "I'm done with the ticket", or a change asked for on the PR. A merged PR is run-review's.
---

# Opening a PR

The stages' rules are AGENTS.md's, and in full the process doc's Task progress (`Docs/development-process.md`): this skill is their order. When `.dev/skills/opening-pr.md` exists, read it too: the project's own additions to these steps, such as a check it runs by hand.

Work in the branch's own worktree. Its task was started with `flow.sh start` as AGENTS.md says: start it first if it wasn't. After each step, run `./Scripts/flow.sh` again and show the developer the checklist when a stage changed: it takes every step that needs no one, and says whose turn is next.

- On exit 2, push a notification when you have a push tool (Claude's `PushNotification`), ask the developer what it names, record their answer as it says, and run it again.
- On a stop because the ticket's note changed, read its diff. A change of scope goes back as the stop names, `task.sh back S1` or `back S2`; one that keeps the scope, such as a typo, is taken with `task.sh ticket --reason <why it keeps the task's scope>`, and a note moved in the vault with `task.sh ticket --path <note> --reason <why>`.

The UI steps use the apple set's `validate-ui` skill and its `ux-design` skill. A project without that set checks its screens as `.dev/skills/opening-pr.md` says: when it says nothing, ask the developer how, and write their answer there in the same PR.

## 1. Check the branch

- It's `<type>/<kebab-slug>`, cut from `origin/main`, not stacked on an unmerged branch, and covers one ticket. Grown past one ticket: stop and propose a split.
- A file `wt.sh new` copied in that has changed in the main checkout since: copy it again with `./Scripts/sync-worktrees.sh <worktree-name>`.

## 2. Resolve conflicts with main

```bash
git -C <worktree> fetch origin
git -C <worktree> merge-tree --write-tree origin/main HEAD > /dev/null || git -C <worktree> rebase origin/main
```

Run it first, on the branch's commits, and again once the work is committed (step 3), since `merge-tree` reads only commits, before the candidate (S6). Rebase only on a conflict, and then before the candidate: a rebase makes a new candidate, whose checks and review start over. `task.sh candidate` and `publish.sh` refuse a conflicting branch, naming its files.

## 3. Commit and pass the checks (S4–S5)

- Commit the implementation with its tests (`git commit -F <file>`, as AGENTS.md says), then `./Scripts/task.sh stage S4 completed`. A change to Swift outside tests with no test is refused: add the tests it needs, or pass `--no-tests --reason <why it needs none>`.
- `flow.sh` runs the config's checks (`./Scripts/config.sh checks`) on the commit, and reruns only those that haven't passed on it. A check that changes the sources fails: commit what it regenerated or reformatted, and `flow.sh` takes the new commit back through S4. Don't edit the worktree while they run, as with `flow.sh` in the background: a check whose worktree changed while it ran fails too.
- With the Apple commands, `build.sh` compiles the app and its extensions and `test.sh` only the test bundles. `test.sh --kit <Kit>` is for iterating only.
- **Size**: over `size.target` is fine up to `size.limit` (`./Scripts/config.sh size.limit`). Never squeeze code to fit. Over the limit, split the work, or ask the developer to approve a count with room for the review's fixes, and on their yes run `./Scripts/approved.sh --reason "<their words>" -- PR_SIZE_OVERRIDE="<their words>" ./Scripts/pr-size.sh --up-to <count>` in the worktree (AGENTS.md).
- **A UI change**: validate it with the `validate-ui` skill, previews first and the simulator in a subagent, with its flags on (`./Scripts/run.sh --flag <name>`), and off where a gate hides its entry point.

## 4. Record the candidate (S6)

A change is visual when anything a screen shows changes, on any platform the app ships on (`./Scripts/config.sh platforms`): its layout or style, a flow (a sheet that no longer opens), a control's state (a timer that pauses), or a value now filled in. When unsure, it's visual.

For a visual change, once the last change is committed, formatting included:

1. Take the screenshots of each changed screen and state with `validate-ui`'s subagent, in light and dark, with the flags on; on another platform, as its Other platforms says.
2. Check them against the `ux-design` skill's Audit checklist: fix what fails and take them again, or note why it stays.
3. Keep them, and the previews worth showing, right after taking them, one call for each thing shown:
   ```bash
   ./Scripts/evidence.sh add <simulator|preview> <image>... --caption "<what it shows>" --sources <path>...
   ```
   The caption labels the capture on the captures' page and is its alt text on the PR. In a PR of several fixes, it names the fix. Leave out a capture of this source that shouldn't be the candidate's, such as one kept without a caption, with `./Scripts/evidence.sh drop <id>... --reason <why>`.

Then record the candidate:

- Visual: `./Scripts/task.sh candidate`. It needs, for each changed Swift file with a line that starts with `#Preview`, a `preview` capture whose `--sources` name it, or `--no-preview --reason <why its previews can't show the change>`.
- Not visual: `./Scripts/task.sh candidate --no-ui --reason <why>`, with `--no-ui-reason <what keeps every screen the same>` when the changes match the config's `ui.detect`.

## 5. Fix what the review finds (S7–S8)

`flow.sh` hands the candidate to the reviewer and records its outcomes. Act on each finding as AGENTS.md's rules for the review's findings say: what you fix by its severity, and what you ask the developer first, [recording the wait](#waiting-on-the-developer).

- Record each of their answers: `task.sh decide <id> <accept|reject|extend> --reason <the developer's words>`, or `task.sh decide extend --reason <the developer's words>` for a fix beyond the ticket that no finding's id names.
- For a choice between behaviours of the product, the options are the remedies, and accepting the risk for a Medium finding only. Put the one they chose in the fix's `--reason`, and in a file outside the worktree, with what was asked and chosen, that the recheck reads: `flow.sh --context <file>`.

To fix, run `./Scripts/task.sh back S4 --reason <why>`, with `--fix <id>` for a Low one you fix too, commit, and complete S4. The fix returns through the checks and a new candidate, with new captures when it changes what a screen shows. A fix that changes the design goes back to S2 instead (S1 for a routine task), as `flow.sh` names. The recheck is targeted when the fix touches only the files the findings name, and full otherwise: say otherwise with `flow.sh --coverage <targeted|full> --reason <why>`, on any run before the recheck, which the task keeps for it.

Run at most two rounds of fixes on your own. When the third review still has findings that need action, `flow.sh` stops: show the developer what's left, and record what they decide, `task.sh decide round --reason <the developer's words>` or `task.sh decide <id> <accept|reject> --reason <the developer's words>`. A review that needs nothing more passes the final gate (S8).

## 6. Ask what's still open

Settle any open question before the PR, such as a decision the ticket left open or an assumption to confirm, [recording the wait](#waiting-on-the-developer). With nothing to ask, go on: the PR opens without the developer asking for it. Screenshots wait for no approval here: the developer approves them on the PR.

## 7. Publish the PR

```bash
./Scripts/publish.sh --title "<imperative sentence of the outcome>" --body <filled-in template file> \
  [--screenshot <capture id>[#<alt text>]]...
```

- **Title**: a plain imperative sentence, like `main`'s history ("Show the saved filter when the list reopens"), with no `feat:` prefix and no trailing period. It becomes the squash commit's subject.
- **Body**: a copy of `.github/pull_request_template.md` with every section filled and its comments deleted. It becomes the squash commit's body. Size is the `pr-size.sh` count, Ticket the ticket note's name (None for a chore), and Schema change and Flags agree with the classification and the diff. No Artifact link, and no mention of an agent. `publish.sh` refuses a body that breaks any of these, and adds the Local review section itself. When the count changes, an update without `--body` writes it in the PR's Size itself, keeping any edit the developer made on GitHub, while `--body` replaces the whole body. A PR of several fixes gives each its own section under What changed, and its own commit.
- **Screenshots**: for a visual change, the captures that show it best, with alt text: `./Scripts/evidence.sh list --candidate <commit>` lists their ids. One it marks as kept after the candidate was recorded reaches the PR only on a new candidate, which the reviewer reads: `./Scripts/task.sh back S6 --reason <why>`. They're attached to the PR, never committed.
- **The captures' page**: for a visual change, `publish.sh` prints its path. Present it to the developer after every publish: with an Artifact tool, as Claude has, publish it as an Artifact, with its images under `captures/` as its files, to the same Artifact each time; without one, as in Codex, open it (`open <path>`) and give its path. Never put it in the PR's body, its comments, or the repository.

Every later push goes through `publish.sh` too: it updates the same PR, and keeps its screenshots of the same candidate unless `--screenshot` names new ones.

## 8. Stop for the developer's review (S9)

Report the PR's URL, the captures' Artifact or page, what was verified, and what the review found and what you fixed. Push a notification when you have a push tool (Claude's `PushNotification`), one line that leads with what to act on: "PR #<number> ready for review: local review clean after 1 fix". Then stop.

- A change the developer asks for, exactly as asked: `task.sh back S4 --by developer --reason <the developer's words>`, then steps 3, 4 and 7. Its candidate passes S7 without the reviewer, since the developer reviews it again. A change that goes further, such as a fix of what a PR review they asked for found: `task.sh back S4 --reason <why>`, then steps 3 to 5 and 7, with a `targeted` recheck: `flow.sh --coverage targeted --reason <why>`, on any run before it. Either return marks the PR a draft, which GitHub doesn't merge, and is refused while GitHub can't be reached or the PR is closed: tell the developer what the refusal says. Where GitHub takes no draft, as on a private repository of a personal account, the return goes on and warns that the PR can merge until the next publish: tell the developer not to merge it before then. `publish.sh` marks it ready with the next candidate, as it does every PR it updates, unless the config sets `pr.draft`, when only the developer marks a PR ready.
- Never merge, approve, or enable auto-merge, and leave the ticket open. Don't start the feature's next slice until this PR merges: an independent ticket in another worktree is fine.
- When the developer says the PR merged, review the run (`run-review` skill), then run `./Scripts/merged.sh` in the worktree, after closing its workspace in Xcode (`XcodeCloseWorkspace`) in a project with the Apple commands. End your reply by asking the developer to run `/compact`.

## Waiting on the developer

`flow.sh` records the wait at its own stops for the developer, and the command that records their answer ends it. Any other question in the chat: `./Scripts/task.sh wait start --reason <what's asked>` right before asking, and `./Scripts/task.sh wait end` once they answer. `wait start` runs no idle step, so the checkout's simulators stay booted while you wait.
