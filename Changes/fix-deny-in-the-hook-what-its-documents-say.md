Kind: minor

- The agents' hook denies what its documents say it denies:
  - every `gh pr close`, since closing a PR is the developer's, with or without `--delete-branch`;
  - `git send-pack` and a git alias, set for a command or by `git config`, which runs a push by a name of its own;
  - `gh repo delete`, `archive`, `unarchive` and `rename`, as the repository's settings are;
  - a `cp` or `mv` of a `.dev` folder into a checkout, which takes its `tasks/` with it;
  - `simctl bootstatus -b`, which boots as `simctl boot` does.
- Under `pr.noTrace`, it denies `gh issue create` and a comment that `gh issue close`, `gh issue reopen` or `gh pr reopen` leaves. `Docs/options.md` no longer lists `gh pr ready` there, since every project's hook denies it.
- The check of the developer's words, and the rule that hands their calls back from a subagent, read `approved.sh`, `task.sh` and `dev` as the first word of a call that names one, so a wrapper such as `arch`, `stdbuf`, `/usr/bin/time` or `script` doesn't hide them. And a call naming one of them beside grammar the hook doesn't read, such as `bash -c`, is denied, as one naming `gh` or `git` is.
- In a Codex call, a start by a relative script path is denied, naming the absolute path, since Codex's hook input gives the session's folder, not the call's. The start's own refusal of a start no hook saw names its script's absolute path too. `./Scripts/dev flow start` and `./Scripts/dev task start` are stamped as the scripts' starts are.
- A `gh api` call is a comment's only on an issue's, a PR's or a commit's comments and the replies to one, so a ref or a file whose path ends in `comments` or `replies` is read as the write it is. Every rule reads a `gh api` write one way, so a call with `-X GET` and fields is a read for each.
- The process doc's list of what the hook doesn't catch names a fast-forward of the main checkout's `main`, a write to `.git/config`, an edit of the hooks' own entries, and Xcode MCP's file tools.
- Migration: none.
