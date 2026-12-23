---
name: opening-pr
description: Take a ticket's finished work through the flow's stages to an open PR (checks, candidate, local review and fixes, captures after the code review, publish.sh), then stop for the developer's review. Use when the work is done, for "open a PR", "ship it", "push this", "send it for review", "I'm done with the ticket", or a change asked for on the PR. A merged PR is run-review's.
---

# Opening a PR

This skill gives the order and the commands that take a ticket's finished work to an open PR. The rules are AGENTS.md's, and each command's details are in the process doc's Task progress (`Docs/development-process.md`).

When `.dev/skills/opening-pr.md` exists, read it too: the project's own additions to these steps, such as a check it runs by hand.

## Through every step

- Work in the branch's own worktree.
- The task was started with `flow.sh start`, as AGENTS.md says. When it wasn't, start it first, unless the developer said the ticket doesn't use the flow: then this skill doesn't apply, and the branch is pushed with `git push` and its PR opened with `gh pr create`.
- After each step, run `./Scripts/flow.sh` again: it takes every step that needs no one, and says whose turn is next. Show the developer the checklist when a stage changed.
- When `flow.sh` exits 2, ask the developer what it names, record their answer as it says, and run it again.
- When the ticket's note changes under the task, read what changed:
  - A change of scope is taken by `task.sh classify` while S1 is active. Later it goes back to classify the task again, `task.sh back S1 --reason <what changed>`, or to design it again once S3 has a result, `task.sh back S2 --reason <what changed>`.
  - A change that keeps the scope, such as a typo, needs nothing: every review reads the note at its path.
  - A note moved in the vault is pointed at with `task.sh ticket --path <note>`.
- The UI steps use the apple set's `validate-ui` skill and its `ux-design` skill. A project without that set checks its screens as `.dev/skills/opening-pr.md` says: when it says nothing, ask the developer how, and write their answer there in the same PR.

## 1. Check the branch

- The branch is `<type>/<kebab-slug>`, cut from `origin/main`, not stacked on an unmerged branch, and covers one ticket. When it has grown past one ticket, stop and propose a split.
- When a file `wt.sh new` copied in has changed in the main checkout since, copy it again: `./Scripts/sync-worktrees.sh <worktree-name>`.

## 2. Resolve conflicts with main

```bash
git -C <worktree> fetch origin
git -C <worktree> merge-tree --write-tree origin/main HEAD > /dev/null || git -C <worktree> rebase origin/main
```

- Rebase only on a conflict, and before the candidate (S6): a rebase makes a new candidate, whose checks and review start over.
- `task.sh candidate` and `publish.sh` refuse a conflicting branch, naming its files.

## 3. Commit and pass the checks (S4–S5)

1. Commit the implementation with its tests.
2. Complete S4: `./Scripts/task.sh stage S4 completed`. It refuses a change to Swift outside tests that has no test: add the tests it needs, or pass `--no-tests --reason <why it needs none>`.
3. Run `./Scripts/flow.sh`. It runs the config's checks (`./Scripts/config.sh checks` lists each with its command) on the commit, and reruns only those that haven't passed on it.
   - A check that changes the sources fails. Commit what it regenerated or reformatted, and `flow.sh` takes the new commit back through S4.
   - Don't edit the worktree while the checks run, as with `flow.sh` in the background: a check whose worktree changed while it ran fails too.
   - With the Apple commands, `build.sh` compiles the app and its extensions and `test.sh` only the test bundles. `test.sh --kit <Kit>` is for iterating only.

**Size.** `./Scripts/pr-size.sh` prints the count. Over `size.target` is fine up to `size.limit` (`./Scripts/config.sh size.limit`). Over the limit, AGENTS.md's Size rules apply: split the work, or record the count the developer approves with `./Scripts/pr-size.sh --up-to <count> --reason <what they said>` in the worktree.

**A UI change.** Validate it with the `validate-ui` skill, previews first and the simulator in a subagent, with its flags on (`./Scripts/run.sh --flag <name>`), in both flag states.

### A PR of several fixes

- Commit each fix as it's finished, with its tests, before you start the next, so no file holds two fixes' changes.
- Before each of those commits, run the checks that rewrite the sources, such as a format check (`./Scripts/config.sh checks` lists them). What a check re-lays then lands in the commit that wrote it, not in a later fix's.
- Once a candidate is recorded (S6), add commits and rewrite none: a candidate is its commit.

When fixes were written together, take them apart in the working tree, not only in the index, since those checks read the working tree:

1. Save each fix's hunks as a patch, outside the worktree. Keep each patch's context: a zero-context patch can land a line off its place.
2. Put the files back as the last commit has them.
3. For one fix at a time:
   1. Apply its patch: `git apply <patch>`.
   2. Run those checks.
   3. Stage the fix with everything the checks changed.
   4. Read the staged diff.
   5. Commit.
4. Keep the patches until the last fix is committed. When git rejects one because a check re-laid a line of its context, make it again from the saved one, against the latest commit.

## 4. Record the candidate (S6)

Once the last change is committed, formatting included, record the candidate:

- **Visual**: `./Scripts/task.sh candidate`. Its captures follow its code review (step 5), so a code finding's fix never takes them again.
- **Not visual**: `./Scripts/task.sh candidate --no-ui --reason <why>`. When the changes match the config's `ui.detect`, add `--no-ui-reason <what keeps every screen the same>`.

A change is visual when anything a screen shows changes, on any platform the app ships on (`./Scripts/config.sh platforms`): its layout or style, a flow (a sheet that no longer opens), a control's state (a button now disabled), or a value now filled in. When unsure, it's visual.

## 5. Fix what the review finds, and take the captures (S7–S8)

`flow.sh` hands the candidate to the reviewer and records its outcomes: a visual candidate's code first, on its diff, and its captures once you take them.

AGENTS.md's Review and the PR says which findings you fix, which you ask the developer about first, and how many rounds you run on your own. The command for each case:

- **A finding you fix**: `./Scripts/task.sh back S4 --reason <why>`, with `--fix <id>` for each Low one you fix too. Then fix it, commit, and complete S4 (step 3). The fix returns through the checks and a new candidate (step 4).
  - A fix that changes the design goes back to S2 instead (S1 for a routine task), as `flow.sh` names.
  - The recheck is targeted when the fix touches only the files the findings name, and full otherwise. To say otherwise, run `flow.sh --coverage <targeted|full> --reason <why>` on any run before the recheck: the task keeps it for the recheck.
- **A finding the developer decides**: `task.sh decide <id> <accept|reject> --reason <what they said>`. The run's review offers to log an accepted one.
- **A choice between behaviours of the product**: the reviewer asks it in its questions, and its options are the remedies. Record the one the developer chose with `task.sh answer <review id> --reason <what they said>`. Every later review's handoff gives it to the reviewer.
- **A third review that still needs action**: `flow.sh` stops. Show the developer what's left, and record what they decide: `task.sh decide round --reason <what they said>` for another round, or `task.sh decide <id> <accept|reject> --reason <what they said>` for a finding.

A review that needs nothing more passes the final gate (S8).

### The captures

For a visual candidate, `flow.sh` stops for its captures once no finding of its code needs action:

1. Take the screenshots of each changed screen and state with `validate-ui`'s subagent, with the flags on, in the matrix that skill builds from the ticket's variants:
   - the previews, in each variant the ticket names;
   - the simulator's interactions, in one appearance at the default text size, with a variant previews can't show;
   - another platform, as that skill's Other platforms says.
2. Check them against the `ux-design` skill's Audit checklist. Fix what fails, through step 3 and a new candidate, or note why it stays.
3. Keep them, and the previews worth showing, right after taking them, one call for each thing shown:
   ```bash
   ./Scripts/evidence.sh add <simulator|preview> <image>... --caption "<what it shows>" --sources <path>...
   ```
   - The caption labels the capture on the captures' page and is its alt text on the PR. In a PR of several fixes, it names the fix.
   - Give each changed Swift file with a line that starts with `#Preview` a `preview` capture whose `--sources` name it. No script checks it: the reviewer's handoff names each file no preview capture names.
   - Leave out a capture of this source that shouldn't be the candidate's: `./Scripts/evidence.sh drop <id>... --reason <why>`.
4. Record them: `./Scripts/task.sh captures`.
5. Run `./Scripts/flow.sh`, which has the same review judge them. That is no round of fixes.

A fix of what the captures' review finds goes back as above. Its candidate's code is reviewed again before its captures, and you take again only the captures whose sources the fix changed.

## 6. Ask what's still open

- Settle any open question before the PR, such as a decision the ticket left open or an assumption to confirm.
- With nothing to ask, go on: the PR opens without the developer asking for it.
- Screenshots wait for no approval here: the developer approves them on the PR.

## 7. Publish the PR

```bash
./Scripts/publish.sh --title "<imperative sentence of the outcome>" --body <filled-in template file> \
  [--screenshot <capture id>[#<alt text>]]...
```

Every later push goes through `publish.sh` too. It updates the same PR, and keeps its screenshots of the same candidate unless `--screenshot` names new ones.

No script checks the title or the body, so they carry these rules:

- **Title**: a plain imperative sentence, like `main`'s history ("Show the saved filter when the list reopens"), with no `feat:` prefix and no trailing period. It becomes the squash commit's subject.
- **Body**: a copy of `.github/pull_request_template.md`, kept outside the worktree, as in the session's scratchpad, with every section filled and its HTML comments deleted. It becomes the squash commit's body.
  - Ticket: the ticket note's name, or None for a chore started with `--no-ticket`.
  - What changed: a PR of several fixes gives each its own section, and its own commit (step 3).
  - Flags: the development flag whose case of the config's `flags.type` the diff adds or removes, or whose gate a changed line makes, with how to turn it on. Otherwise None, with a flag the work sits behind named in How to verify.
  - Schema change: Yes when the task is classified with the risk the config gives a schema change (`./Scripts/config.sh risks`), and No otherwise.
  - Size: the `pr-size.sh` count.
  - No Artifact link, and no mention of an agent.
  - `publish.sh` adds the Local review section itself, with the review's quotes neutralized.
  - On an update, `--body` replaces the whole body. Without it, `publish.sh` writes a changed count in the PR's Size itself and keeps any edit the developer made on GitHub.
- **Screenshots**: for a visual change, the captures that show it best, with alt text. `./Scripts/evidence.sh list --candidate <commit>` lists their ids. They're attached to the PR, never committed.
- **The captures' page**: for a visual change, `publish.sh` prints its path. Present it to the developer after every publish, and never put it in the PR's body, its comments, or the repository:
  - with an Artifact tool, as Claude has, publish it as an Artifact, with its images under `captures/` as its files, to the same Artifact each time;
  - without one, as in Codex, open it (`open <path>`) and give its path.

## 8. Stop for the developer's review (S9)

1. Report the PR's URL, the captures' Artifact or page, what was verified, and what the review found and what you fixed.
2. Push a notification when you have a push tool (Claude's `PushNotification`): one line that leads with what to act on, such as "PR #<number> ready for review: local review clean after 1 fix".
3. Stop. Never merge, approve, or enable auto-merge, and leave the ticket open.

Don't start the feature's next slice until this PR merges. An independent ticket in another worktree is fine.

### A change the developer asks for at S9

- **Exactly as asked**: `task.sh back S4 --by developer --reason <what they said>`, then steps 3 and 4, step 5's captures for a visual change, and step 7. Its candidate passes S7 without the reviewer, since the developer reviews it again.
- **While a return of your own waits for its review**, `--by developer` is refused: their change goes in that candidate, which the reviewer reads.
  - Make the change in the work under way. Only when a later stage has a result, go back first: `task.sh back S4 --reason <why>`, after `task.sh answer <review id> --reason <what they said>` when a review's questions block a stage.
  - Note their words at once, so the run's review finds the correction: `task.sh note "<what they said>"`.
- **A change that goes further**, such as a fix of what a PR review they asked for found: `task.sh back S4 --reason <why>`, then `flow.sh --coverage targeted --reason <why>`, since the flow's own recheck is full there, then steps 3 to 5 and 7.
- **What a return does to the PR**: either return marks it a draft, which GitHub doesn't merge, until `publish.sh` marks it ready with the next candidate. `publish.sh` marks ready every PR it updates. When GitHub doesn't take the draft, the return is refused: tell the developer what the refusal says.

### When the developer says the PR merged

1. Review the run (`run-review` skill).
2. In a project with the Apple commands, close the worktree's workspace in Xcode (`XcodeCloseWorkspace`).
3. Run `./Scripts/merged.sh` in the worktree.
4. End your reply by asking the developer to run `/compact`.

## Waiting on the developer

- You record no wait. `flow.sh` records one at each of its own stops for the developer, and the command that records their answer ends it.
- A question you ask in the chat at any other moment runs no idle step. So in a project with the Apple commands, shut the checkout's simulators down yourself once a check is done: `./Scripts/simulators.sh shutdown`.
