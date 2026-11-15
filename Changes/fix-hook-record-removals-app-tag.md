Kind: minor

- The agents' hook denies the removals that took a task's records past it, each with a denial that names `merged.sh`, which removes them once the PR merges, and the developer:
  - `git worktree remove` of a worktree that holds them, by its path or by its last parts, as git finds it. Git counts no ignored file, so it removed one without `--force`.
  - an `rm` or an `mv` of an existing checkout's `.dev` or root that holds them, as `rm -rf .worktrees/<x>` or `mv .dev .dev.bak`;
  - `git stash -a` and `--all` in such a checkout, a stash whose first word is an option read as the push git makes of it;
  - a brace's or a glob's spelling of a removal there, as `mv .dev/tasks{,.bak}`, `rm -rf .dev/{tasks,review}` and `rm -rf .dev/task*`, while `rm .dev/*.log` still passes.
- A call behind `timeout`, `nice`, `caffeinate`, `xargs` or `mise exec … --` reads as the call it runs, the wrapper's options read as getopt reads them, clusters included. So `approved.sh` behind one is denied to a subagent, which it passed. For the session it runs, where the hook used to read its step and deny it.
- On a PR's reviews endpoint, `gh api` reads only the `event=` field, in every spelling of a field option. So a COMMENT review's inline comments pass whatever their paths and text name, such as `Merged.swift`, while an APPROVE, on `…/reviews` or `…/reviews/<id>/events`, is still denied.
- A mention of `@claude` or `@codex`, in any case, in a `gh` call that writes, such as a comment, a review or an issue, is denied, as `publish.sh` already refuses one in a PR's body. A read, such as `gh search`, a view or a list, passes.
- A `gh` command's help, `--help` or `-h` right after it, passes, where `gh pr create --help` was denied as opening a PR.
- A `cd` in a `( … )` subshell no longer moves where the hook stamps a later start, which that start then refused.
- A project's release tag: on the developer's yes, `approved.sh --reason "<their words>" -- git push <remote> v<version>` pushes one `v<version>` tag of a commit on `origin/main`, as `refs/tags/<tag>` with `--no-follow-tags`, so `push.followTags` sends no other tag beside it, and records it like its other steps.
  - It refuses any other tag or ref, more than one, and every tag in dev-flow's own checkout, where `merged.sh` tags each version.
  - The Apple block says the agent pushes the release's tag that way, where it left the push to the developer.
  - The hook's and `approved.sh`'s messages say who tags what, where they said `merged.sh` makes every version's tag.
- `approved.sh`'s `gh` steps run with `GH_REPO` set to origin's repository, as every other `gh` call the flow makes does. In a clone with an `upstream` remote, gh could take upstream's repository for theirs.
- The README's "What it guards" and the process doc say:
  - what the hook denies of a PR's edits and of the repository's settings;
  - that the `gh api` rule reads the command's words, not a payload from `--input`, a file or a substitution;
  - what else the hook doesn't read, a folder above a checkout among it.
- Migration: none.

## History

- **2026-11-15**: approved.sh pushes an app's release tag on the developer's yes ("approved.sh tags it"): one `v<version>` tag of a commit on `origin/main`, recorded like its other steps, so the developer never types it. This reverses the 2026-11-14 spec's "Refuse those too" for an app's tag only. Its reason, that every project pins the tag, fits only dev-flow's, whose versions `merged.sh` still tags on a release's merge.
