---
name: opening-pr
description: The stages every change passes before it becomes a pull request — conflict check, the local checks and size limit, UI validation and its captures, the review candidate, the reviewer's local review and fixing what it finds, the final gate, the developer's input on open questions, publishing the PR with its report and screenshots, the developer's review — and stopping after the PR is open. Use when the developer says "open a PR", "create a pull request", "ship it", "push this", "send it for review", "I'm done with the ticket", or whenever a branch's work is finished and needs to land on main.
---

# Opening a PR

The rules behind these steps are in `Docs/development-process.md` ("Task progress" has every stage's rules). Run every step from the branch's own worktree, never from the main checkout. The task was started with `./Scripts/flow.sh start` when the worktree was set up, with its ticket note (`--ticket`), or for a chore with no ticket `--no-ticket` and a short note of its why and what done looks like, in a file outside the worktree that every review reads (`--context`). After each step below, run `./Scripts/flow.sh` again and show the developer the checklist it prints when a stage changed: it takes every step that needs no one, and says whose turn is next. When it exits 2, ask the developer what it names, record the answer as it says, and run it again. When it stops because the ticket's note changed, read its diff: a change of scope goes back to classify or design the task again (`task.sh back S1` or `back S2`), and one that keeps it, such as a typo, is taken with `task.sh ticket --reason <why it keeps the task's scope>`.

When `.dev/skills/opening-pr.md` exists, read it too: the project's own additions to these steps, such as a check it runs by hand.

The UI steps below use the apple set's `validate-ui` skill and its `ux-design` skill. A project without that set checks its screens as `.dev/skills/opening-pr.md` says: when it doesn't say, ask the developer how, and write their answer there in the same PR.

## 1. Check the branch

- The branch is `<type>/<kebab-slug>` (`feat`, `fix`, `chore`, `refactor`, `docs`, `test`), cut from `origin/main`, and not stacked on another unmerged branch.
- The worktree has its untracked files, which `wt.sh new` copied in and `flow.sh start` checked. One that changed in the main checkout since is copied again with `./Scripts/sync-worktrees.sh <worktree-name>`.
- It covers one ticket. If it grew past one ticket, stop and propose a split to the developer before going further.

## 2. Resolve conflicts with main

```bash
git fetch origin
git merge-tree --write-tree origin/main HEAD > /dev/null || git rebase origin/main
```

Rebase only when `merge-tree` reports a conflict; squash merge doesn't need an up-to-date branch. Do it before the candidate (S6), since a rebase makes a new one, and its checks and review start over. `task.sh candidate` and `publish.sh` run the same check on a fresh fetch, and refuse a branch that conflicts, naming the files.

## 3. Pass the checks (S4–S5)

Commit the implementation with its tests and complete S4 (`./Scripts/task.sh stage S4 completed`). Write a commit message of several lines to a file in the session's scratchpad and commit it with `git commit -F <file>`, since the agents' hook doesn't read `$'…'` quotes and denies a git call beside them. A change to Swift outside tests with no test added or changed is refused: add the tests it needs, or say why it needs none with `--no-tests --reason <why>`. `flow.sh` then runs the checks `.dev/config.json` lists on that commit, which `./Scripts/config.sh checks` prints, and reruns only the ones that haven't passed on it.

Every check must pass on the commit. A check that changes the sources doesn't pass: commit what it regenerated or reformatted, and `flow.sh` takes the new commit back through S4's rules and checks it. So don't edit the worktree while the checks run, as with `flow.sh` in the background: a check whose worktree changed while it ran doesn't pass either, whatever changed it. With the Apple commands, `test.sh` runs only the test bundles and never compiles the app or its extensions, which `build.sh` does, and `test.sh --kit <Kit>` is only for runs while iterating.

- **Over the size target** (`./Scripts/config.sh size.target`): fine up to the hard limit (`size.limit`), since the target is for estimates and a PR often lands bigger. Only logic and infrastructure count, the development process's files included: tests, demo fixtures, generated files, localizations, other docs, and assets don't. Don't squeeze code to get under a number. Over the limit, split the work. Going past it is the developer's decision, recorded once: ask them, and on their yes run `./Scripts/approved.sh --reason "<their words>" -- PR_SIZE_OVERRIDE="<their words>" ./Scripts/pr-size.sh` in the worktree. The task records it, so its later checks and pushes pass up to that count, and a count past it needs their approval again. The agents' hook denies the variable in a command of your own.
- **UI change**: verify it with the `validate-ui` skill: its components' previews first, through Xcode's MCP server, then in the simulator what previews can't show, in a subagent on the session's model and effort, as that skill describes, with the relevant flags on (`./Scripts/run.sh --flag <name>`). Check both flag states.

## 4. Record the candidate (S6)

A change is visual when anything a screen shows changes, not only its layout or styling: a flow (a sheet that no longer opens), a control's state (a timer that pauses), or a value now filled in, on every platform the app ships on (`./Scripts/config.sh platforms`). When unsure, treat it as visual.

For a visual change, take the screenshots of each changed screen and state once the last change is committed, formatting included, with the `validate-ui` skill's subagent, in light and dark mode, with the relevant flags on. A platform beyond the iPhone takes its screenshots as the `validate-ui` skill's Other platforms says. Check them against the `ux-design` skill's audit checklist, so the change looks like Apple built it: fix what fails and take them again, or note why it stays. Keep them, and the previews worth showing, right after taking them:

```bash
./Scripts/evidence.sh add simulator <image>... --caption "<what it shows>"
./Scripts/evidence.sh add preview <image>... --caption "<what it shows>"
```

The caption labels each capture on the captures' page and gives its alt text on the PR, so say what it shows, and in a PR with several fixes, which fix. Images that show different things go in calls of their own. A capture of this source that shouldn't be the candidate's, such as one an earlier version kept without a caption, which the candidate refuses, is left out with `./Scripts/evidence.sh drop <id>... --reason <why>`, and the reviewer sees why.

Then record the candidate: `./Scripts/task.sh candidate`, or `task.sh candidate --no-ui --reason <why>` when nothing a screen shows changed. When the changes match the project's `ui.detect`, `--no-ui` also needs `--no-ui-reason <what keeps every screen the same>`. A visual candidate needs a preview capture naming each changed Swift file that declares a preview, a line that starts with `#Preview`, as its source (`evidence.sh add preview <image> --caption "<what it shows>" --sources <file>`), or `--no-preview --reason <why its previews can't show the change>`.

## 5. Fix what the review finds (S7–S8)

`flow.sh` hands the candidate to the task's reviewer and records its code and UI/UX outcomes. Go through its findings:

1. **Decide.** Critical and High are fixed. Medium is fixed, unless the developer accepts its risk. Low can wait without asking the developer, and the PR's report lists it. Before rejecting a finding, accepting a risk, or a fix beyond the ticket, ask the developer, wait ([recording the wait](#waiting-on-the-developer)), and record the answer with `task.sh decide <id> <accept|reject|extend> --reason <what the developer decided>`, or for a fix beyond the ticket that no finding's id names, `task.sh decide extend --reason <what the developer decided>`. Ask too, whatever the finding's severity, before a fix that is a choice between behaviours of the product, such as a finding whose remedies each change what the app does: give the remedies as the options, with accepting the risk as one, and put the one the developer chose in the fix's `--reason`, and in a file with what was asked and chosen, outside the worktree, that the recheck reads: `flow.sh --context <file>`.
2. **Fix** with `task.sh back S4 --reason <why>` (`--fix <id>` for a Low one you fix too), commit, and complete S4. A finding whose fix changes the design goes back to S2 instead (S1 for a routine task), so its architecture review comes before it's built: `flow.sh` names the stage. The fix returns through the checks and a new candidate, with new captures if it changes what a screen shows. `flow.sh` gives its recheck targeted coverage when the fix touches only the files the findings name, and full otherwise; say otherwise with `flow.sh --coverage <targeted|full> --reason <why>` when you know better.

Run at most two rounds of fixes on your own. If the third review still has findings that need action, `flow.sh` stops: show the developer what's left. Once the review needs nothing more, `flow.sh` passes the final gate (S8).

## 6. Ask for the developer's input

Settle any open question before the PR exists, such as a decision the ticket didn't settle or an assumption the developer should confirm, and wait for the answers, [recording the wait](#waiting-on-the-developer). When there's nothing to ask, go on without waiting: the PR opens without the developer asking for it. Screenshots don't wait for approval here: the developer approves them on the PR (step 8).

## 7. Publish the PR

```bash
./Scripts/publish.sh --title "<Imperative sentence describing the outcome>" --body <filled-in template file> \
  [--screenshot <capture id>[#<alt text>]]...
```

- **Title**: a plain imperative sentence, like the history on `main` ("Show the saved filter when the list reopens"). No `feat:` prefix and no trailing period, which `publish.sh` refuses. It becomes the squash commit subject.
- **Body**: copy `.github/pull_request_template.md` (`Templates/pull_request_template.md` in dev-flow's own checkout), fill in every section, and delete the HTML comments. It becomes the squash commit body. Paste the `pr-size.sh` count into Size, and name the ticket note under Ticket. `publish.sh` refuses a body that misses a section or keeps a comment, whose Size isn't the count, whose Ticket isn't the task's note (None for a chore), whose Schema change or Flags disagree with the classification and the diff, or that links an Artifact or mentions an agent. After a fix changes the count, pass the body again with its new Size. When the PR lands several fixes, as a bundle of same-area bugs does, give each one its own section under What changed. Each should also be its own commit, so the reviewer can step through them. `publish.sh` adds the Local review section: the candidate, its checks, where the task's time went, the review's outcomes, and each finding fixed, decided, or deferred.
- **Screenshots**: for a visual change, pick the captures that show it best (`evidence.sh list --candidate <commit>` lists their ids), with alt text. gh attaches them to the PR, and they're never committed.
- **The captures' page**: for a visual change, `publish.sh` writes a page of every capture of the candidate, each labelled with its caption, and prints its path. Present it to the developer after every publish of a visual candidate. When you have an Artifact tool, as Claude does, publish the page as an Artifact, with its images under `captures/` as its files, to the same Artifact each time. Codex has none: open the page locally (`open <path>`) and give the developer its path. Never add the page to the PR: not in its body, its comments, or the repository.

`publish.sh` runs the final gate again, pushes, opens the PR, copies the ticket to `.dev/review/<PR number>/`, writes a visual candidate's captures' page there, and ticks what the size doesn't count as viewed (`mark-viewed.sh`). Run it again for every later push: it updates the same PR, keeps the screenshots it shows of the same candidate unless `--screenshot` names new ones, and returns the task to the PR stage itself once the developer's review had started.

## 8. The developer's review (S9) and stop

Report the PR URL, for a visual change the Artifact's link or the page's path, what was verified, and what the review found and what you fixed. [Notify](#notifications) the developer that the PR is ready for review. Then stop:

- When the developer asks for changes that are exactly what they asked, record them with `task.sh back S4 --by developer --reason <what the developer asked>`, and take them through steps 3, 4 and 7: the checks run, a visual change gets new captures, and the candidate passes S7 without the reviewer, since the developer reviews it again on the same PR, whose report says the candidate wasn't independently reviewed. A change that goes further than what they asked is recorded with `task.sh back S4 --reason <why>` and goes through step 5 too, with a `targeted` recheck. Their approval isn't recorded on its own: their merge completes S9, which `merged.sh` records.
- Never merge, approve, or enable auto-merge. Only the developer merges.
- Don't start the next slice of the same feature until this PR merges. An independent ticket in another worktree is fine.
- Leave the ticket open. When the developer says the PR merged, review the run first (`run-review` skill), while the task's record is in the worktree, then run `./Scripts/merged.sh` in the worktree. It records the merge, marks the ticket done (`writing-tickets` skill), runs the after-merge step, and removes the worktree and local branch. End your reply by asking the developer to run `/compact`. In a project with the Apple commands, first close the worktree's workspace in Xcode (`XcodeCloseWorkspace`), since Xcode keeps an open workspace's DerivedData in use: `merged.sh` refuses while it's open, and its after-merge step, `./Scripts/clean-derived.sh`, deletes the worktree's DerivedData and simulators.

## Waiting on the developer

`flow.sh` records the wait itself when it stops for the developer's decision (exit 2) at a stage that is neither blocked nor theirs, and the command that records their answer ends it: `task.sh decide`, `answer` for a review's questions, `approve`, `stage S3 completed --reason`, `stage <id> active` after another block, `switch`, or a return with `back`. A blocked stage (`[!]`), S9 and S10 count as waiting on the developer already. Whenever the task otherwise pauses for the developer's answer in the chat, at any stage, record it: `./Scripts/task.sh wait start --reason <what's asked>` right before asking, and `./Scripts/task.sh wait end` once they answer. The timings then count it as waiting on the developer, not as the stage's own time, and the checklist shows the question while it's open. `flow.sh`'s stops and the candidate's record run the project's idle step, such as an app's `./Scripts/simulators.sh shutdown`, but `wait start` runs none, since a check may still be using what it frees: shut the checkout's simulators down yourself once a check is done.

## The session's settings

When the session's model or effort changes in the middle of a task, the developer's own change or one after a usage limit they said to go on from with another model, record it at once: `./Scripts/task.sh switch --model <id> [--effort <level>] --reason <why>`. The stage the task is at runs on the new settings, and the stages done keep the ones they ran on.

## Notifications

The developer often follows the session from their phone. When you're waiting on them, for a decision `flow.sh` stopped on or a PR ready for review (step 8), push a notification if you have a push tool. In Claude that's `PushNotification`, one line that leads with what to act on, such as "PR #<number> ready for review: local review clean after 1 fix". Codex has no push tool and skips this.
