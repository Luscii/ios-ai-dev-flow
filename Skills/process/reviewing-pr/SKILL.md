---
name: reviewing-pr
description: Review a colleague's open PR for the developer, in a detached worktree at its head (peer-review.sh start), with a changed screen checked in the simulator, each comment shown to the developer worded as their own, and only those they pick posted as one review (peer-review.sh post). Use when the developer names a peer's PR to review, for "review PR 123", "review this PR", or once the peer pushed again, for "recheck PR 123". The review of a ticket's own candidate is opening-pr's.
---

# Reviewing a Peer's PR

The developer was asked to review a colleague's PR, and names it. This is the second of the flow's two flows, and it runs no task, stage, timing or reviewer: the session reads the PR, and the developer decides what is said. Its rules are AGENTS.md's ("Reviewing a peer's PR"), with their details in the process doc (`Docs/development-process.md`).

The colleague may not use the flow. Nothing the session writes reaches them but the comments the developer picks, posted under the developer's account.

When `.dev/skills/reviewing-pr.md` exists, read it too: the project's own additions to this skill, such as the standards its team reviews against, or how it runs a screen with its team's own scripts.

**Change and push nothing in the PR's worktree**: no edit, no commit, and no command that rewrites its files, such as a formatter. A fix you'd make is a comment.

## 1. Make the PR's worktree

```bash
./Scripts/peer-review.sh start <PR>
```

It makes `.worktrees/pr-<PR>` in the main checkout, detached at the PR's head and set up as `wt.sh new` sets a ticket's up, and prints its path last. Run it from any checkout, then work in that worktree by its path. It also prints:

- where the PR left its base, with the `git diff` that shows its changes;
- whether the config's `ui.detect` matches the changes, with the lines it matches (step 3);
- on a recheck, the review posted before and the commits pushed since (step 6).

## 2. Read the PR

1. Read its description and what others already said, so no comment repeats one: `gh pr view <PR> --json title,body,comments,reviews`, and the comments on its lines, `gh api repos/{owner}/{repo}/pulls/<PR>/comments`.
2. Read the issue or ticket it links. One in a tracker you can't open is the developer's to paste: ask for it.
3. Read the whole diff, with the command `start` printed, then the code around each change: what calls it, the types it touches, and its tests.
4. Judge it against the project's vision (its AGENTS.md's Vision, or `Docs/vision.md` when it has one) and its standards: its AGENTS.md, its lint config, and the patterns of the code beside the change.

Look for what a colleague would want to hear before the merge: a bug, a case the change misses, behaviour that differs from what the issue asks, a test that doesn't cover the change, and a departure from the project's patterns. Leave out what CI's checks report, such as formatting and lint, and matters of taste.

## 3. Check a changed screen

When `start` says `ui.detect` matches the changes, build the PR in its worktree and check each screen it changes in the simulator, in each state the change touches.

1. Run the screen as the apple set's `validate-ui` skill says, when the project has it, and judge it against that set's `ux-design` skill's checklist, when the project has it. Without that set, run it as `.dev/skills/reviewing-pr.md` says, and when that file says nothing of it or doesn't exist, ask the developer how the project runs a screen.
2. Keep a screenshot of each screen and state you checked in the main checkout's `.dev/peer-reviews/<PR>/captures/`, which git doesn't track, named for what it shows.
3. The captures stay on this computer: never attach one to the PR, and never publish one. `evidence.sh` keeps a task's captures, and this flow has no task, so it isn't used here.

When `start` says `ui.detect` matches none of the changes, no screen needs a check. When it says nothing of `ui.detect`, the config has none: check a screen only when the diff shows one changes.

## 4. Show the developer each comment

Write each comment as it would read on GitHub, and show them all in the chat, numbered, each with its file and line. When step 3 took captures, open their folder for the developer (`open <folder>`) and say what each shows.

- **Worded as the developer's own**: in the first person, in the language and tone the PR's own conversation uses, as a question or a suggestion with its reason.
- **No mention of the flow**, an agent, a model or a review tool, and no finding's id or severity. Nothing reads as "the review found".
- **One point per comment, on the line it's about.** GitHub takes a comment only on a line the PR's diff shows, an added or deleted line or one of a hunk's context. A point about a whole file, or about the PR as a whole, goes in the review's own text.
- **Say which you'd post** and which are minor, so the developer picks quickly.

Then ask the developer which to post, as one question: all of them, none, or the numbers they name. Take any rewording they give, and show a comment again when you rewrote more than they said. While you wait, push a notification when you have a push tool (Claude's `PushNotification`).

With nothing worth a comment, say so and post nothing.

## 5. Post the ones they pick

Write the picked comments, each as the developer left it, to a JSON file outside the worktree:

```json
{
  "body": "<the review's own text, or leave the key out>",
  "comments": [
    {"path": "<the file, from the repository's root>", "line": 12, "body": "<the comment>"}
  ]
}
```

A comment's line is its number in the PR's version of the file. One on a line the PR deletes adds `"side": "LEFT"`, with the line's number in the base's version.

```bash
./Scripts/peer-review.sh post <PR> --comments <file>
```

- It posts them as one review with the `COMMENT` event, under the developer's account, on the commit the worktree is at. It keeps what it posted in the main checkout's `.dev/peer-reviews/<PR>/`, with that commit.
- It never approves and never requests changes. The verdict is the developer's, on GitHub.
- It refuses a text that matches one of the config's `pr.attribution` patterns, and posts nothing. Reword that comment, show the developer the new wording, and post again.
- When GitHub refuses the review, nothing was posted: a comment names a line the diff doesn't show. Correct the line and post again.
- Never comment on the PR or review it any other way, such as `gh pr comment`, `gh pr review` or a `gh api` write: with the config's `pr.noTrace`, the agents' hook denies each.

Give the developer the review's URL, which the command prints.

## 6. Recheck when the peer pushes

When the developer says the peer pushed again, or asks for a recheck, run `./Scripts/peer-review.sh start <PR>` again. It brings the worktree to the PR's new head, and names the last review's record and the commits pushed since.

1. Read the record, the comments as posted, and the peer's replies: `gh api repos/{owner}/{repo}/pulls/<PR>/comments`.
2. Read only the changes of the commits since, with the `git diff` it prints. When it says the branch was rewritten, read the PR's changes whole again.
3. Tell the developer, comment by comment, which the new commits address, which they don't, and which the peer answered instead.
4. A new point goes through steps 4 and 5 again, and a screen changed since through step 3.

## 7. Once the PR is merged or closed

When the developer says the PR merged or closed, remove its worktree from the main checkout: `git worktree remove .worktrees/pr-<PR>`, with `--force` when git refuses over files the build left. The record in `.dev/peer-reviews/<PR>/` stays.
