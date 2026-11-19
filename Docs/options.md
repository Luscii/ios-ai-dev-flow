# Options

dev-flow-work has the options below, for a project that shares its repository with people who don't use the flow. Each one is off when left out.

## In `.dev/.env`

The main checkout's `.dev/.env` is each clone's own file, which git ignores. It's read on every run, and these are all its lines:

| Line | What it gives | Where |
|---|---|---|
| `DEV_FLOW_VAULT` | The folder of the project's notes | The process doc's Tickets |
| `DEV_FLOW_FRAMEWORK_VAULT` | The folder where a run's review logs dev-flow-work's findings | Below |
| `DEV_FLOW_REVIEWER_ENV` | A reviewer's variables | Below |
| `DEV_FLOW_REVIEW_<FAMILY>` | The review command of a family another CLI runs | The process doc's Reviews |
| `DEV_FLOW_SHELL_<FAMILY>` | The variable that CLI sets, by which the start tells its family | The process doc's "What the start refuses" |
| `DEV_FLOW_SESSION` | The CLI `wt.sh` starts a session with | The process doc's Worktrees |

### `DEV_FLOW_REVIEWER_ENV`: a reviewer's variables, by name or with a value

A review runs in a fresh environment. This line lists what it gets beyond the defaults, split by spaces or commas:

- `NAME` copies the variable's value from the session that runs the review.
- `NAME=value` gives the reviewer that value, whatever the session has. A leading `~/` reads from `HOME`.

```
DEV_FLOW_REVIEWER_ENV="CODEX_HOME=~/.codex-work CLAUDE_CONFIG_DIR=~/.claude-work"
```

With values, a review signs in with the same account whichever account the session started on. A value can't hold a space or a comma, since those split the entries.

### `DEV_FLOW_FRAMEWORK_VAULT`: where this clone logs dev-flow-work's own findings

The run's review logs dev-flow-work's findings in the folder this line names: a whole path, from `/` or `~/`.

```
DEV_FLOW_FRAMEWORK_VAULT=~/Notes/dev-flow-work
```

It wins over the same line in `~/.config/dev-flow/settings`, which is used only when `.dev/.env` doesn't have the line at all. A line that is there but empty, or that isn't a whole path, names no folder, and the settings file still isn't used: the findings then go to the project's own backlog, as they do on a computer that names no folder.

## In the environment, for the suites

The suites shorten the flow's limits with these variables, read from the environment of the command that runs. A run that sets one leaves no record of it, so a session never does.

| Variable | What it limits | Left out |
|---|---|---|
| `DEV_FLOW_REVIEW_TIMEOUT` | A review's run, in seconds | 30 minutes |
| `DEV_FLOW_IDLE_TIMEOUT` | The `idle` step, in seconds | 2 minutes |
| `DEV_FLOW_BOOT_MARGIN` | The wait after a boot, in seconds | 5 seconds |
| `DEV_FLOW_SIMCTL_TIMEOUT` | Every `simctl` call, in seconds | Each call's own: 30 seconds for a listing, a create or a pair, 15 for a shutdown with the listing that checks it, 2 minutes for a boot, 3 for the wait for it to finish, 5 for the others |
| `DEV_FLOW_POLL_INTERVAL` | `mark-viewed.sh`'s wait between its reads of the PR, in seconds | 2 seconds |

## In `.dev/config.json`

`publish.sh`, `pr-size.sh`, the `pre-push` hook and `merged.sh` read these from the config a task started with, as every gate does, so an edit applies from the next task. The agents' hook reads `pr.noTrace` from the main checkout's config on every call.

A value of another type than these tables give, such as `"noTrace": "true"`, and a key under `pr`, `install`, `worktree` or `size` that they don't list are refused, naming the key, where they'd read as left out: by the start, S4, S5, install and `dev doctor`, in a worktree's config and in its main checkout's. A key set to `null` is left out.

| Key | Value | Left out |
|---|---|---|
| `size.command` | A shell command that prints the size's count | The built-in count |
| `pr.draft` | `true` | The PR opens as ready |
| `pr.title` | A regular expression | A title with a type prefix is refused |
| `pr.viewed` | `false` | The files the size leaves out are ticked as viewed |
| `pr.report` | `"local"` | The local review's report goes in the PR's body |
| `pr.attribution` | A list of regular expressions | Nothing is checked |
| `pr.noTrace` | `true` | The hook denies none of the calls below |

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

`publish.sh` opens a new PR as a draft, and leaves a PR it updates a draft or ready as it finds it: only the developer marks one ready. Without the option, `publish.sh` marks ready every PR it updates. A return, `task.sh back`, still marks the PR a draft, so a PR the developer had marked ready can't merge at the candidate the task went back from. They mark it ready again once the next candidate is published, as the developer decided on 2026-11-16.

### `pr.title`

A title must match the pattern, and the rule against a type prefix isn't applied, so a team's own format passes, such as `feat(scope): Subject (ABC-123)`. A title that ends with a period is still refused. The PR's own title is checked the same way on an update.

### `pr.viewed`

With `false`, `publish.sh` never runs `mark-viewed.sh`.

### `pr.report`

With `"local"`, the PR's body carries no local review report, and neither of its two markers.

- **On the PR**, `publish.sh` writes two sections of its own after the body's, each only when it has something to show:
  - `## Screenshots`: the captures chosen with `--screenshot`.
  - `## Follow-ups`: each finding of the code review and of the design review that was neither fixed nor decided, with its place, what was found and its remedy. It names no reviewer, model, severity or finding number.
- **A PR template with either heading fails every publish**, the first one included, since `publish.sh` takes what a body writes under them for its own, and the body then misses the template's heading. `dev doctor` fails such a template while the option is on.
- **For the developer's review**, the full report is in `.dev/review/<PR>/report.md` in the worktree. If it can't be written, `publish.sh` says so, and running it again writes it.
- **After the merge**, `merged.sh` puts the full report in the ticket's note, quoted under the merge's comment. It builds it from the task's record, so the note has it even when the file is missing.

### `pr.attribution`

`publish.sh` refuses to push when a pattern matches the outgoing body or the message of any commit the branch adds, ignoring case. It names the commit or the body, the pattern, and the text that matched. A pattern that isn't a regular expression is refused too, since it would check nothing.

### `pr.noTrace`

The agents' hook, for both families, also denies:

- `gh pr comment`, `gh pr review` in any form, `gh issue comment`, `gh issue create`, and a comment that `gh issue close`, `gh issue reopen` or `gh pr reopen` leaves, `-c` or `--comment` in any spelling. Every project's hook denies `gh pr ready` and `gh pr close`, the flow's and the developer's.
- Any `gh api` write, read as gh reads its options: one with a method other than `GET`, or with a field or an input and no method, and every GraphQL call, reads included.

An agent reads a PR with `gh pr view` and `gh api` GETs, with fields as their query too. The option is the main checkout's: a worktree whose own config leaves it out or turns it off doesn't loosen it. A step `approved.sh` runs on the developer's yes, such as a change of the repository's settings, is theirs rather than an agent's trace: the hook reads an `approved.sh` call only up to the script, and `approved.sh` runs no comment, review or ready mark. The flow's own marks aren't an agent's either: a return marks the PR a draft, and `publish.sh` marks it ready on an update unless `pr.draft` is set.

## Running as a private layer

A project can run the flow over a team's repository with nothing of it tracked: the config, the thin package, the bootstrap, the shims, the skills and the rules are files git doesn't track, and colleagues' checkouts and the history stay as they are. Install, `doctor.sh`, S5's comparison of the setup and `wt.sh new` read these on every run.

| Key | Value | Left out |
|---|---|---|
| `install.private` | `true` | Install writes the project's tracked files |
| `install.hooks` | The folder of the project's own git hooks, from the root | dev-flow-work's three hooks alone |
| `install.skipSkills` | A list of skill names | Every skill of the configured sets is linked |
| `worktree.generate` | A shell command | `wt.sh new` runs `./Scripts/dev generate --auto` when `Scripts/generate.sh` is there |

```json
"install": { "private": true, "hooks": "hooks", "skipSkills": ["writing-spec", "writing-tickets", "roadmap"] },
"worktree": { "generate": "./Scripts/generate.sh" },
"sync": ["Scripts/Tool/Package.swift", "Scripts/Tool/Package.resolved", "Scripts/Tool/Sources", "AGENTS.local.md"]
```

### Pinning dev-flow-work

A project's `Scripts/Tool/Package.swift` pins dev-flow-work by exact tag, under the name `dev-flow-work`, as `Templates/Tool/Package.swift` does:

```swift
let devFlow: Package.Dependency =
  if let path = ProcessInfo.processInfo.environment["DEV_FLOW_PATH"], path.isEmpty == false {
    .package(name: "dev-flow-work", path: path)
  } else {
    .package(url: "https://github.com/<owner>/dev-flow-work.git", exact: "<version>")
  }
```

The target's products name the same package: `.product(name: "DevFlow", package: "dev-flow-work")`. A pin that isn't an exact version, such as a commit, stops install once the bootstrap's build has resolved it, before install writes any of the project's files, and `doctor.sh` and S5's comparison report it. They also check that the last resolve was of the manifest's version, and that the checkout is at it. A bump is an edit of the version, as its release's Migration says, then `./Scripts/dev install`.

### `install.private`

Install writes and removes no file git tracks, and keeps what it writes out of `git status`. The option is the main checkout's: every worktree of the clone is private when its config says so, even one whose own copy of the config is edited. One whose copy is missing is refused, as any checkout with no config is, until `./Scripts/sync-worktrees.sh <worktree>` in the main checkout brings it.

- **No PR template** is written. `publish.sh` checks the body against the team's, or the framework's when the team has none.
- **No shim over a tracked script.** A team's `Scripts/build.sh` stays the team's, even one that is a shim it tracked, and the command is `./Scripts/dev build`. The commands table in the flow's rules names it that way, and so does every message of the flow. A size past the limit runs by `./Scripts/dev pr-size` alone, in every project: `approved.sh` refuses the shim's call, which here could run the team's own `Scripts/pr-size.sh`, which records no approval.
- **`flow.sh` and `task.sh` are never left out**, since the agents' hook reads a task's start by those names. A tracked file at either path stops install.
- **Any other tracked file where install writes or removes stops it** before anything is written, naming each: the bootstrap, a hook, a link, a file it merges the flow's entries into, a link, a chain hook or a shim of a command the tool no longer has, which it would remove, and anything under `Scripts/Tool`.
- **A link among a destination's folders is followed.** When a tracked `.codex` links to `config/codex`, install's block would land in `config/codex/config.toml`, so a tracked file there stops install too. A file's own link is followed too, as install writes through it, even to a target that isn't there, such as a tracked file deleted without staging. A link that leads out of the checkout isn't checked, since no file there is the repository's.
- **The flow's rules go in `AGENTS.local.md`**, not `AGENTS.md`. The team's `AGENTS.md` points at it, or the project's agents read it some other way.
- **The repository's GitHub settings are the team's.** `doctor.sh` checks none of them, and `merged.sh` records a PR merged by any method without a warning.
- **`.git/info/exclude`** gets each path the layer holds that git doesn't already ignore, before install writes any of them: `.dev`, `.worktrees` and `Scripts/Tool` whole, the bootstrap, the shims, the hooks, the links, and the files it merges into. The file is the clone's, shared by its worktrees. Turning the option off leaves its lines there. A rule of the team's `.gitignore` that brings a path back, such as `!Scripts/*.sh`, outranks that file: install then stops before it writes any of the layer's files, naming the path and the rule.
- `doctor.sh` and S5's comparison report a tracked path, and a path of the layer that git no longer ignores.

**Nothing under `Scripts/Tool` is tracked in a private layer.** The bootstrap builds the tool before any command runs, and that build resolves the thin package, so it can rewrite a tracked `Package.resolved` before install gets to refuse it. The developer accepted this on 2026-11-10, rather than change the bootstrap.

### `install.hooks`

Install sets `core.hooksPath` to `Scripts/hooks`, which stops a team's own hooks. With this option, install writes a chain hook there for each of dev-flow-work's three and for each executable hook in the project's folder:

- dev-flow-work's hook runs first. When it refuses, the project's doesn't run.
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

- **The sync** brings a worktree with no config or bootstrap of its own the main checkout's `.dev/config.json` and `Scripts/dev` first, from any checkout, and syncs each worktree by its own config's `sync`, the main checkout's for one with none. `sync` lists the rest of the layer's own files, the thin package's among them: its `Package.swift`, `Package.resolved` and `Sources`, never its `.build`.
- **Install**, in a private layer, runs by the bootstrap the sync brought: `./Scripts/dev install`. A worktree the sync gave no `Scripts/Tool/Package.swift` stops there, with the fix.
- **Generate** is the command this key gives, run with `bash -c` in the worktree, in place of `./Scripts/dev generate --auto`.
- **A branch with commits of its own**, which `flow.sh start` refuses, is told this same setup to run before its start: `./Scripts/dev install` in a private layer, and this command.
