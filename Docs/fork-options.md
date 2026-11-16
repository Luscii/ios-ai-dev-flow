# The fork's options

This repository is a private fork of dev-flow. It adds the options below, for a project that shares its repository with people who don't use the flow. Each one is off when left out, so a project that sets none behaves as it does on upstream dev-flow.

The fork makes no releases and keeps no changelog of its own: a project pins it by commit, and this file is where its options are documented, along with how it takes upstream's releases.

## In `.dev/.env`

The main checkout's `.dev/.env` is each clone's own file, which git ignores. It's read on every run.

### `DEV_FLOW_REVIEWER_ENV`: a reviewer's variables, by name or with a value

A review runs in a fresh environment. This line lists what it gets beyond the defaults, split by spaces or commas:

- `NAME` copies the variable's value from the session that runs the review, as upstream does.
- `NAME=value` gives the reviewer that value, whatever the session has. A leading `~/` reads from `HOME`.

```
DEV_FLOW_REVIEWER_ENV="CODEX_HOME=~/.codex-work CLAUDE_CONFIG_DIR=~/.claude-work"
```

With values, a review signs in with the same account whichever account the session started on. A value can't hold a space or a comma, since those split the entries.

### `DEV_FLOW_FRAMEWORK_VAULT`: where this clone logs dev-flow's own findings

The run's review logs dev-flow's findings in the folder this line names: a whole path, from `/` or `~/`.

```
DEV_FLOW_FRAMEWORK_VAULT=~/Notes/dev-flow-fork
```

It wins over the same line in `~/.config/dev-flow/settings`, which is used only when `.dev/.env` doesn't have the line at all. A line that is there but empty, or that isn't a whole path, names no folder, and the settings file still isn't used: the findings then go to the project's own backlog, as they do on a computer that names no folder.

## In `.dev/config.json`

`publish.sh`, `pr-size.sh`, the `pre-push` hook and `merged.sh` read these from the config a task started with, as every gate does, so an edit applies from the next task. The agents' hook reads `pr.noTrace` from the main checkout's config on every call.

| Key | Value | Left out |
|---|---|---|
| `size.command` | A shell command that prints the size's count | The built-in count |
| `pr.draft` | `true` | The PR opens as ready |
| `pr.title` | A regular expression | A title with a type prefix is refused |
| `pr.viewed` | `false` | The files the size leaves out are ticked as viewed |
| `pr.report` | `"local"` | The local review's report goes in the PR's body |
| `pr.attribution` | A list of regular expressions | Nothing is checked |
| `pr.noTrace` | `true` | The hook's rules are upstream's |

```json
"size": { "target": 400, "limit": 500, "command": "./Scripts/ci-size.sh" },
"pr": {
  "draft": true,
  "title": "^(feat|fix|chore)\\([a-z-]+\\): .+ \\([A-Z]+-[0-9]+\\)$",
  "viewed": false,
  "report": "local",
  "attribution": ["co-authored-by:", "generated with"],
  "noTrace": true
}
```

### `size.command`

The command gives the count that `pr-size.sh`, `publish.sh`, the `pre-push` hook and `merged.sh` use, in place of the built-in rules. It can count what they leave out, such as tests, to match a size check in CI.

- It runs with `bash -c` from the checkout's root.
- `DEV_FLOW_SIZE_COMMIT` is the commit to count, or empty for the whole working tree.
- `DEV_FLOW_SIZE_BASE` is what to count from: `origin/main`, or a merged PR's first parent.
- It prints the count and nothing else on its standard output. What it writes to its standard error shows in the terminal.
- When it exits with an error, or prints anything but a whole number, the size check fails. No count is guessed.

The target, the limit and the developer's `PR_SIZE_OVERRIDE` approval work on its count as they do on the built-in one. `size.target` and `size.limit` are still the config's.

The viewed ticks still follow the built-in rules. A project whose command counts other files turns them off with `pr.viewed`.

### `pr.draft`

`publish.sh` opens a new PR as a draft. Only the developer marks it ready, and an update never changes that: `publish.sh` marks ready none of the PRs it updates, as it does without the option. A return, `task.sh back`, still marks the PR a draft, as upstream's does, so a PR the developer had marked ready can't merge at the candidate the task went back from. They mark it ready again once the next candidate is published, as the developer decided on 2026-11-16.

### `pr.title`

A title must match the pattern, and the rule against a type prefix isn't applied, so a team's own format passes, such as `feat(scope): Subject (ABC-123)`. A title that ends with a period is still refused. The PR's own title is checked the same way on an update.

### `pr.viewed`

With `false`, `publish.sh` never runs `mark-viewed.sh`.

### `pr.report`

With `"local"`, the PR's body carries no local review report, and neither of its two markers.

- **On the PR**, `publish.sh` writes two sections of its own after the body's, each only when it has something to show:
  - `## Screenshots`: the captures chosen with `--screenshot`.
  - `## Follow-ups`: each finding of the code review and of the design review that was neither fixed nor decided, with its place, what was found and its remedy. It names no reviewer, model, severity or finding number.
- **A PR template can't use those two headings**, since an update replaces what's under them.
- **For the developer's review**, the full report is in `.dev/review/<PR>/report.md` in the worktree. If it can't be written, `publish.sh` says so, and running it again writes it.
- **After the merge**, `merged.sh` puts the full report in the ticket's note, quoted under the merge's comment. It builds it from the task's record, so the note has it even when the file is missing.

### `pr.attribution`

`publish.sh` refuses to push when a pattern matches the outgoing body or the message of any commit the branch adds, ignoring case. It names the commit or the body, the pattern, and the text that matched. A pattern that isn't a regular expression is refused too, since it would check nothing.

### `pr.noTrace`

The agents' hook, for both families, also denies:

- `gh pr ready`, `gh pr comment`, `gh pr review` in any form, and `gh issue comment`.
- Any `gh api` call but a plain read: one with a method, a field or an input option, and every GraphQL call, reads included.

An agent reads a PR with `gh pr view` and plain `gh api` GETs. The option is the main checkout's: a worktree whose own config leaves it out or turns it off doesn't loosen it. A step `approved.sh` runs on the developer's yes, such as a change of the repository's settings, is theirs rather than an agent's trace: the hook reads an `approved.sh` call only up to the script, as upstream's does, and `approved.sh` runs no comment, review or ready mark. The flow's own marks aren't an agent's either: a return marks the PR a draft, and `publish.sh` marks it ready on an update unless `pr.draft` is set.

## Running as a private layer

A project can run the flow over a team's repository with nothing of it tracked: the config, the thin package, the bootstrap, the shims, the skills and the rules are files git doesn't track, and colleagues' checkouts and the history stay as they are. Install, `doctor.sh`, S5's comparison of the setup and `wt.sh new` read these on every run.

| Key | Value | Left out |
|---|---|---|
| `install.private` | `true` | Install as upstream's |
| `install.hooks` | The folder of the project's own git hooks, from the root | dev-flow's three hooks alone |
| `install.skipSkills` | A list of skill names | Every skill of the configured sets is linked |
| `worktree.generate` | A shell command | `wt.sh new` runs `Scripts/generate.sh --auto` when it's there |

```json
"install": { "private": true, "hooks": "hooks", "skipSkills": ["writing-spec", "writing-tickets", "roadmap"] },
"worktree": { "generate": "./Scripts/generate.sh" },
"sync": ["Scripts/Tool/Package.swift", "Scripts/Tool/Package.resolved", "Scripts/Tool/Sources", "AGENTS.local.md"]
```

### Pinning the fork

A project's `Scripts/Tool/Package.swift` pins this fork by commit, under the name `dev-flow-work`. The fork has no versions of its own.

```swift
let devFlow: Package.Dependency =
  if let path = ProcessInfo.processInfo.environment["DEV_FLOW_PATH"], path.isEmpty == false {
    .package(name: "dev-flow-work", path: path)
  } else {
    .package(url: "https://github.com/<owner>/dev-flow-work.git", revision: "<the commit's 40 characters>")
  }
```

The target's products name the same package: `.product(name: "DevFlow", package: "dev-flow-work")`. Both names are accepted, `dev-flow` and `dev-flow-work`, with no option. `doctor.sh` and S5's comparison check that the last resolve was of the manifest's commit, and that the checkout is at it. A bump is an edit of the commit, then `./Scripts/dev install`.

### `install.private`

Install writes and removes no file git tracks, and keeps what it writes out of `git status`. The option is the main checkout's: every worktree of the clone is private when its config says so, even one whose own copy of the config is edited. One whose copy is missing is refused, as upstream refuses any checkout with no config, until `sync-worktrees.sh` brings it.

- **No PR template** is written. `publish.sh` checks the body against the team's, or the framework's when the team has none.
- **No shim over a tracked script.** A team's `Scripts/build.sh` stays the team's, even one that is a shim it tracked, and the command is `./Scripts/dev build`. The commands table in the flow's rules names it that way. A team's own `Scripts/pr-size.sh` makes the size check `./Scripts/dev pr-size` too: the check's message names it so, and `approved.sh` runs a size past the limit by that call, refusing the team's script, which records no approval.
- **`flow.sh` and `task.sh` are never left out**, since the agents' hook reads a task's start by those names. A tracked file at either path stops install.
- **Any other tracked file where install writes or removes stops it** before anything is written, naming each: the bootstrap, a hook, a link, a file it merges the flow's entries into, a link, a chain hook or a shim of a command the tool no longer has, which it would remove, and anything under `Scripts/Tool`.
- **A link among a destination's folders is followed.** When a tracked `.codex` links to `config/codex`, install's block would land in `config/codex/config.toml`, so a tracked file there stops install too. A file's own link is followed too, as install writes through it, even to a target that isn't there, such as a tracked file deleted without staging. A link that leads out of the checkout isn't checked, since no file there is the repository's.
- **The flow's rules go in `AGENTS.local.md`**, not `AGENTS.md`. The team's `AGENTS.md` points at it, or the project's agents read it some other way.
- **The repository's GitHub settings are the team's.** `doctor.sh` checks none of them, and `merged.sh` records a PR merged by any method without a warning.
- **`.git/info/exclude`** gets each path the layer holds that git doesn't already ignore, before install writes any of them: `.dev`, `.worktrees` and `Scripts/Tool` whole, the bootstrap, the shims, the hooks, the links, and the files it merges into. The file is the clone's, shared by its worktrees. Turning the option off leaves its lines there. A rule of the team's `.gitignore` that brings a path back, such as `!Scripts/*.sh`, outranks that file: install then stops before it writes any of the layer's files, naming the path and the rule.
- `doctor.sh` and S5's comparison report a tracked path, and a path of the layer that git no longer ignores.

**Nothing under `Scripts/Tool` is tracked in a private layer.** The bootstrap builds the tool before any command runs, and that build resolves the thin package, so it can rewrite a tracked `Package.resolved` before install gets to refuse it. The developer accepted this on 2026-11-10, rather than change the bootstrap.

### `install.hooks`

Install sets `core.hooksPath` to `Scripts/hooks`, which stops a team's own hooks. With this option, install writes a chain hook there for each of dev-flow's three and for each executable hook in the project's folder:

- dev-flow's hook runs first. When it refuses, the project's doesn't run.
- The project's hook runs next, with the same arguments, and `pre-push` with the same input. Its exit status is the hook's.
- A hook only the project has, such as `post-checkout` or `post-merge`, is passed through.
- The folder is a plain path from the root, such as `hooks`, of letters, digits, `.`, `_`, `-` and `/`, and not `Scripts/hooks`.
- A `core.hooksPath` that names the folder, as a team's own setup leaves it, doesn't stop install, as one that names any other folder does: install sets it to `Scripts/hooks`, whose chain hooks go on running the folder's.
- A hook the project adds later is reported by `doctor.sh` until install runs. A chain hook the config no longer asks for, after the folder changes or the option goes, is removed by install.

The option works with or without `install.private`.

### `install.skipSkills`

Install doesn't link the named skills, so the project's own folder of that name isn't refused, and a link an earlier install made is removed. `project.skills` still chooses the sets.

### `worktree.generate` and a config git doesn't track

`wt.sh new` sets a worktree up although nothing of the layer is in it:

- **The sync list** is the main checkout's when the worktree has no config of its own, with `.dev/config.json` itself copied first. `sync` lists the rest of the layer's own files, the thin package's among them: its `Package.swift`, `Package.resolved` and `Sources`, never its `.build`.
- **Install**, in a private layer, runs by the main checkout's bootstrap, copied in as `Scripts/dev`: `./Scripts/dev install`. A worktree the sync gave no `Scripts/Tool/Package.swift` stops there, with the fix.
- **Generate** is the command this key gives, run with `bash -c` in the worktree, in place of `Scripts/generate.sh --auto`.
- **A branch with commits of its own**, which `flow.sh start` refuses, is told this same setup to run before its start: `./Scripts/dev install` in a private layer, and this command.

## Syncing upstream

The fork takes upstream's releases when the developer asks, one release per PR, merged as a merge commit. The clone keeps upstream as a remote it only fetches from:

```bash
git remote add upstream git@github.com:<owner>/dev-flow.git
git remote set-url --push upstream DISABLE
```

A sync goes through the flow like a ticket, with these steps in order:

1. **Fetch the release**: `git fetch upstream --tags`, then read its `CHANGELOG.md` entry, its Migration included. A sync merges a version's tag, so the fork is always on a release that upstream reviewed and tagged. That tag is `upstream/main`'s head when nothing has merged there since the release.
2. **Make the worktree**: `./Scripts/wt.sh new chore/sync-upstream-<version>`, with `-` for each `.` in the version, as in `chore/sync-upstream-3-7-0`.
3. **Merge without committing**: `git -C <worktree> merge --no-ff --no-commit <version>`. Resolve each conflict so the fork's options keep working, and with no option set, the behavior stays upstream's. Then `git add` the resolutions. `--no-commit` stops the merge before its commit even when nothing conflicts, so the worktree's `HEAD` stays at `origin/main`, which is the only `HEAD` the start takes.
4. **Start the task** with the merge staged: `flow.sh start --model <id> --no-ticket --context <note>`. The note goes outside the worktree and names the version, the conflicts and how each is resolved. `MERGE_HEAD` keeps the merge in progress until S4 commits it. The start also refuses a `.dev/config.json` that differs from HEAD's, because a task keeps the config it starts with. So when the release changes the config, copy the merged one outside the worktree first, put HEAD's back with `git -C <worktree> checkout HEAD -- .dev/config.json`, and start. Then copy the merged config back and `git add` it. The merge stays in progress throughout, and the release's config applies to tasks started after the sync merges.
5. **Classify it as design**, with the risks the changes show: `task.sh classify routine` refuses and names them, as it did with `config`, `contracts` and `modules` for 3.7.0. Upstream brings real logic, so `--logic-unchanged` doesn't fit.
6. **Design it (S2–S3)**: the design is the merge's conflict resolutions, and the architecture review checks them.
7. **Commit the merge (S4)**: `git commit` makes the merge commit, with the fork's `main` and the release as its parents. A test for a resolution goes in the same commit or after it.
8. **Have the developer approve the size** before the candidate. A sync counts upstream's added lines, so it nearly always passes the limit, and only the developer approves that: ask them for a count, and on their yes run `./Scripts/approved.sh --reason "<their words>" -- PR_SIZE_OVERRIDE="<their words>" ./Scripts/pr-size.sh --up-to <count>` in the worktree, which records their approval on the task up to that count.
9. **Record the candidate** with `task.sh candidate --no-ui --reason <why> --no-changelog-reason <why>`, since the fork makes no releases and keeps no `Changes/` file.
10. **Publish, and merge as a merge commit**: the PR's body says so, and the developer picks "Create a merge commit" on GitHub. A squash would leave the fork's `main` without upstream's commits, so the next sync would have no common history to merge from, and every file both sides changed would conflict again. So in the fork's own checkout, `doctor.sh` expects GitHub to allow merge commits, and names them when it doesn't, with the command that allows them. The other settings it checks are upstream's.
11. **Review the run and record the merge**, as for any PR: the `run-review` skill, then `./Scripts/merged.sh`. In the framework's own checkout, S10 tags the merge commit with the first version `CHANGELOG.md` names. A sync's merge instead brings in upstream's released commits, whose tags the clone fetched at step 1:
    - `merged.sh` pushes each of them that `origin` lacks, unchanged, and tags the merge with none, so a tag names the same commit in both repositories. A tag `origin` has already, such as one pushed by hand, is left as it is.
    - A push that fails leaves the merge recorded, and running `merged.sh` again pushes the tags.
    - `merged.sh` doesn't warn about a sync's merge commit, as it does about another PR's.
12. **Move the project's pin**, in each project on the fork, in the order the release's Migration gives (see [Pinning the fork](#pinning-the-fork)):
    - First, run the Migration's steps that must happen on the version before, such as copying a removed skill while its link still resolves.
    - Then edit the commit in `Scripts/Tool/Package.swift` to the merge commit, together with any code or config edits the new version needs before it builds, and run `./Scripts/dev install`.
    - Then do the rest of the Migration, and finish with `./Scripts/doctor.sh`.
