# Options

dev-flow-work has the options below, for a project that shares its repository with people who don't use the flow. Each one is off when left out, and a project that sets none of them runs as the [process doc](development-process.md) says.

## Running as a private layer

A project can run the flow over a team's repository with nothing of it tracked. The config, the thin package, the bootstrap, the shims, the skills and the rules are files git doesn't track, so colleagues' checkouts and the history stay as they are. Install, `doctor.sh`, S5's comparison of the setup and `wt.sh new` read these keys of `.dev/config.json` on every run.

| Key | Value | Left out |
|---|---|---|
| `install.private` | `true` | Install writes the project's tracked files |
| `install.hooks` | The folder of the project's own git hooks, from the root | The flow's three hooks alone |
| `install.skipSkills` | A list of skill names | Every skill of the configured sets is linked |
| `worktree.generate` | A shell command | `wt.sh new` runs the worktree's `generate.sh --auto`, when it has one |

```json
"install": { "private": true, "hooks": "hooks", "skipSkills": ["writing-spec", "writing-tickets", "roadmap"] },
"worktree": { "generate": "./Scripts/generate.sh" },
"sync": ["Scripts/Tool/Package.swift", "Scripts/Tool/Package.resolved", "Scripts/Tool/Sources", "AGENTS.local.md"]
```

A value of another type than the table gives, such as `"private": "true"`, reads as left out.

### `install.private`

Install writes and removes no file git tracks, and keeps what it writes out of `git status`. The option is the main checkout's: every worktree of the clone is private when its config says so, whatever the worktree's own copy of the config says.

- **No PR template** is written. A PR's body follows the team's own template, which the project's `.dev/skills/opening-pr.md` names.
- **No shim over a tracked script.** A team's `Scripts/build.sh` stays the team's, as does one git tracks as `scripts/build.sh` on a disk that ignores case, and the flow's command of that name runs by the bootstrap, `./Scripts/dev build`. The commands table in the flow's rules names it that way.
- **Any other tracked file where install writes or removes stops it** before anything is written, naming each:
  - the bootstrap, a git hook, a skill's link or the process doc's;
  - a file it merges the flow's entries into: `AGENTS.local.md`, `.claude/settings.local.json`, `.codex/config.toml` and `.mcp.json`;
  - a link or a shim of a command the tool no longer has, which it would remove;
  - anything under `Scripts/Tool`, where resolving the pin writes.
- **The flow's rules go in `AGENTS.local.md`**, not `AGENTS.md`. The team's `AGENTS.md` points at it, or the project's agents read it some other way.
- **Claude's settings go in `.claude/settings.local.json`**, not `.claude/settings.json`, so a team's tracked settings stay theirs. Install merges the agents' hook and auto memory off into it, and keeps the permissions Claude Code saves there.
- **The repository's GitHub settings are the team's.** `doctor.sh` checks none of them, and `merged.sh` records a PR merged by any method without a warning.
- **`.git/info/exclude`** gets each path the layer holds that git doesn't already ignore, before install writes any of them:
  - `.dev`, `.worktrees` and `Scripts/Tool`, each whole;
  - the bootstrap, the shims, the git hooks and the links;
  - the files install merges into.

  The file is the clone's, shared by its worktrees. Turning the option off leaves its lines there.
- `doctor.sh` and S5's comparison report a tracked path, and a path of the layer that git no longer ignores.

### `install.hooks`

Install sets `core.hooksPath` to `Scripts/hooks`, which stops a team's own hooks. With this option, install writes a chain hook there for each of the flow's three and for each executable hook in the project's folder:

- The flow's hook runs first. When it refuses, the project's doesn't run.
- The project's hook runs next, with the same arguments, and `pre-push` with the same input. Its exit status is the hook's.
- A hook only the project has, such as `post-checkout` or `post-merge`, is passed through.
- The folder is a plain path from the root, such as `hooks`, of letters, digits, `.`, `_`, `-` and `/`, and not `Scripts/hooks`.
- A `core.hooksPath` that names the folder, as a team's own setup leaves it, doesn't stop install, as one that names any other folder does. Install sets it to `Scripts/hooks`, whose chain hooks go on running the folder's.
- A hook the project adds later is reported by `doctor.sh` until install runs.

The option works with or without `install.private`.

### `install.skipSkills`

Install doesn't link the named skills, so the project's own folder of that name isn't refused, and a link an earlier install made is removed. `project.skills` still chooses the sets.

### `worktree.generate` and a config git doesn't track

`wt.sh new` sets a worktree up although nothing of the layer is in it:

- **The sync** first brings a worktree with no config or bootstrap of its own the main checkout's `.dev/config.json` and `Scripts/dev`. It then copies what the config's `sync` lists, the main checkout's when the sync runs in a worktree that has none yet. `sync` lists the rest of the layer's own files, the thin package's among them: its `Package.swift`, `Package.resolved` and `Sources`, never its `.build`.
- **Install**, in a private layer, runs by the bootstrap the sync brought, `./Scripts/dev install`, since the worktree has no shim before it.
- **Generate** is the command this key gives, run with `bash -c` in the worktree, in place of `generate.sh --auto`.

A step that fails leaves the worktree, with the steps left as one command line, as in any project. A branch that already has commits, which no command adopts, is set up the same way before its start: `./Scripts/sync-worktrees.sh <worktree>` in the main checkout, then `./Scripts/dev install` and this command in the worktree.

### The pin's fetch

The bootstrap builds the tool in a fresh environment, in every project. It keeps a proxy's and SSH's variables, so a pin by an SSH URL resolves: `HTTP_PROXY`, `HTTPS_PROXY`, `ALL_PROXY` and `NO_PROXY`, in either case, `SSH_AUTH_SOCK`, `GIT_SSH` and `GIT_SSH_COMMAND`.

## Branch types

| Key | Value | Left out |
|---|---|---|
| `branches.types` | A list of the types a branch's name starts with | `feat`, `fix`, `chore`, `refactor`, `docs` and `test` |

```json
"branches": { "types": ["feature", "bugfix", "chore"] }
```

A team's own `pre-push` hook or ruleset can allow other types than the flow's. The list replaces the flow's types, so `wt.sh new feature/dark-mode` makes a worktree and `wt.sh new feat/dark-mode` is refused, naming the list. The slug after the type stays kebab-case. `wt.sh new` reads the list from the config of the checkout it runs in. A value that isn't a list, or a list with no type, reads as left out.

## A project with warnings of its own

| Key | Value | Left out |
|---|---|---|
| `build.warnings` | `"all"`, `"changed-and-new"` or `"none"` | `"all"` |

```json
"build": { "warnings": "changed-and-new" }
```

`build.sh` fails on any warning, which a project that already has hundreds can't pass. This loosens that rule, for every build `build.sh` makes of the app, `--configuration`'s included:

- **`"all"`**: any warning fails the build.
- **`"changed-and-new"`**: a warning fails it only in a file whose content the branch changed or added.
- **`"none"`**: no warning fails it, only an error.

Any other value reads as `"all"`, so a typo never loosens the rule, and `doctor.sh` reports it. A build prints the warnings that fail it, and how many it ignored among the files it compiled.

With `"changed-and-new"`:

- **The branch's files** are those that differ from the commit it left `origin/main` at, not from `origin/main` as it is now: committed, staged, unstaged, and untracked but not ignored.
- **A file only renamed or moved**, its content identical, isn't one, whether or not the move is committed or staged. A renamed file that was edited too is, whole: a warning it had before counts.
- **When git can't tell them**, as with no `origin/main` or too shallow a clone, `build.sh` fails before it builds.
- **A warning in no source file**, such as one of the project's settings, is printed and fails nothing.
- **A warning elsewhere is ignored**, even one the branch caused there, such as by deprecating what an unchanged file calls. So is one in a file git ignores, or in the code a macro expands to.

An incremental build lists only the warnings of the files it recompiles. So the gate's folder keeps a record of the files whose warnings it ignored, and `build.sh` starts from scratch when one of them counts now, as after the rule is tightened or a rebase. That build is a full one.

## Switching DevFlow on and off

The developer types one of these as a whole prompt, with or without a slash before it. A hook on each prompt answers it, and the agent never sees it:

- `dev-flow on` and `dev-flow off` switch DevFlow for the branch the session's folder is on.
- `dev-flow status` shows the current choice.
- Append an existing local branch name to any command, for example `dev-flow off feat/login` or `dev-flow status feat/login`. This works from another worktree. An unknown name changes nothing.
- To turn DevFlow off on `main` or `master`, type `dev-flow off main` or `dev-flow off master` even when that branch is checked out.

| Key | Value | Left out |
|---|---|---|
| `switch.default` | `"on"` or `"off"`, for a branch with no choice of its own | On |

```json
"switch": { "default": "off" }
```

- **Off, DevFlow refuses nothing on that branch**: no merge, approval, push to `main`, `--no-verify`, `core.hooksPath`, `gh pr create`, `pr.noTrace` or size limit is checked by its hooks. Only the project's own hooks and GitHub's rules hold. `flow.sh start` refuses, and asks for `dev-flow on`.
- **On, every rule holds**, whether or not a task was started.
- **The agent knows the state.** Where the config has the key or the branch has a choice, the hook adds a line with it to every other prompt, since the flow's rules are in the agent's context either way.
- **A choice is a branch's**, kept in the main checkout's `.dev/switch/`, which git ignores, and read from every worktree. The config's default is the main checkout's too.
  - `wt.sh new` gives a ticket's branch the choice made for the branch it's run from, and `merged.sh` removes it with the branch.
  - On a detached HEAD, the choice applies only to that worktree. The next time DevFlow sees a branch there, it clears the detached choice and carries it over only if the branch was created since the choice and has no override. Protected branches `main` and `master` never inherit a detached choice.
- **Which branch a command is about**: the one checked out in the folder it runs in, after its `cd` or in `git -C`'s, or the one `gh pr create --head` names. `gh pr merge 12` goes by its folder's branch, not the PR's. A push goes by the local branch it pushes.
- **Only the developer switches it.** While DevFlow is on for the session's branch, or was switched on for any other, the agents' hook refuses an agent's write to the choices. A message from another session arrives inside a tag, so it never reads as the developer's.

## A PR on the team's side

A project's PRs can read like any colleague's, with no sign of the flow on GitHub. `publish.sh`, `pr-size.sh`, the `pre-push` hook and `merged.sh` read these keys from the config the task started with, or the checkout's where there's no task. The agents' hook reads `pr.noTrace` from the main checkout's.

| Key | Value | Left out |
|---|---|---|
| `size.command` | A shell command that prints the size's count | The built-in count |
| `pr.draft` | `true` | The PR opens as ready |
| `pr.report` | `"local"` | The local review's report goes in the PR's body |
| `pr.attribution` | A list of regular expressions | Nothing is checked |
| `pr.noTrace` | `true` | The hook denies none of the calls below |

```json
"size": { "target": 400, "limit": 500, "command": "./Scripts/ci-size.sh" },
"pr": {
  "draft": true,
  "report": "local",
  "attribution": ["co-authored-by:", "generated with"],
  "noTrace": true
}
```

### `size.command`

The command gives the count that `pr-size.sh`, `publish.sh`, the `pre-push` hook and `merged.sh` use, in place of the built-in one. It can leave out what the built-in count takes, such as tests, to match a size check in CI.

- It runs with `bash -c` from the checkout's root.
- `DEV_FLOW_SIZE_COMMIT` is the commit to count, or empty for the whole working tree.
- `DEV_FLOW_SIZE_BASE` is what to count from: `origin/main`, or a merged PR's first parent.
- It prints the count and nothing else on its standard output. What it writes to its standard error shows in the terminal.
- When it exits with an error, or prints anything but a whole number, the size check fails. No count is guessed.

The target, the limit and a count the developer approves with `--up-to` work on its count as they do on the built-in one. `size.target` and `size.limit` are still the config's.

### `pr.draft`

`publish.sh` opens a new PR as a draft, and leaves a PR it updates a draft or ready as it finds it: only the developer marks one ready. Without the option, `publish.sh` marks ready every PR it updates.

A return, `task.sh back`, still marks the PR a draft, so a PR the developer had marked ready can't merge at the candidate the task went back from. They mark it ready again once the next candidate is published. The flow's rules that install writes say so, from the checkout's config.

### `pr.report`

With `"local"`, the PR's body carries no local review report, and neither of its two markers.

- **On the PR**, `publish.sh` writes two sections of its own after the body's, each only when it has something to show:
  - `## Screenshots`: the captures chosen with `--screenshot`.
  - `## Follow-ups`: each finding of the code review and of the design review that was neither fixed nor decided by the developer, with its place, what was found and its remedy. It names no reviewer, model, severity or finding's id.
- **What a body writes under either heading** is taken for publish's own, and replaced on every publish.
- **For the developer's review**, the full report is in `.dev/review/<PR>/report.md` in the worktree. If it can't be written, `publish.sh` says so, and running it again writes it.
- **After the merge**, `merged.sh` puts the full report in the ticket's note, quoted under the merge's comment. It builds it from the task's record, so the note has it even when the file is missing. A task with no ticket has no note, and its report goes with the worktree.

### `pr.attribution`

`publish.sh` refuses to push when a pattern matches the outgoing body or the message of any commit the branch adds, ignoring case. It names the commit or the body, the pattern, and the text that matched. A pattern that isn't a regular expression is refused too, since it would check nothing.

`peer-review.sh post` checks a peer's review the same way: it posts nothing when a pattern matches the review's own text or one of its comments, and names which. It reads the patterns from the main checkout's config.

### `pr.noTrace`

The agents' hook, for both families, also denies:

- `gh pr comment`, `gh pr review` in any form, `gh issue comment` and `gh issue create`;
- a `gh api` write: one with a method other than `GET`, or with a field or an input and no method. A GraphQL call sends its query as a field, so a GraphQL read is denied too.

An agent reads a PR with `gh pr view` and with `gh api` GETs, whose fields are a query when the call gives `-X GET`. A review of a peer's PR still reaches it, through `./Scripts/peer-review.sh post`, which posts the comments the developer picked as one review with the `COMMENT` event (`reviewing-pr` skill).

- **The option is the main checkout's.** A worktree whose own config leaves it out or turns it off doesn't loosen it.
- **The hook reads a command's plain words**, as for its other denials. A call it can't read runs, such as one wrapped in `bash -c` or one that names `gh` through a variable: it guards against an agent's mistake, not an adversary.
- **The flow's own calls aren't an agent's.** `publish.sh` opens and updates the PR, a return marks it a draft, and `peer-review.sh post` posts a peer's review.

## An app in a subfolder

| Key | Value | Left out |
|---|---|---|
| `project.folder` | The folder of the app's workspace, from the root | The workspace is at the root |

```json
"project": { "name": "Summit", "folder": "App" }
```

A repository can keep its workspace, or its Xcode project, in a folder of its own, such as `App/Summit.xcworkspace`. The build names stay the project's: `project.name` still names the workspace, the app's process, unless [`project.appName`](#an-app-with-a-name-of-its-own) does, and the simulators.

- **The builds, the tests and `analyze.sh`** take the workspace there, and so do the search for the checkout's DerivedData and the doctor's check of the UI-test schemes.
- **Tuist runs there**, for `generate.sh`, `graph.sh` and `kit-deps.sh`, which read its `Project.swift`, `Tuist.swift`, `Workspace.swift` and `Tuist/` there. `clean.sh` removes what it generated there, and `format.sh` leaves its manifests alone.
- **Everything else stays at the root**: `.dev/`, `Scripts/`, the Kits' folders and every path the config gives.

## An app with a name of its own

| Key | Value | Left out |
|---|---|---|
| `project.appName` | The built app's name, without `.app` | The app is named after `project.name` |

```json
"project": { "name": "Summit", "appName": "Summit Go" }
```

An app's product can have another name than its workspace, such as `Summit Go.app` built from `Summit.xcworkspace`, when its target sets `PRODUCT_NAME`. The name can have spaces.

- **`run.sh`** installs and launches `<appName>.app`, on a simulator, a device or the Mac.
- **`logs.sh`** streams the process of that name.
- **`config.sh appName`** prints it, for the `validate-ui` skill's own install.
- **Everything else keeps `project.name`**: the workspace, the default scheme, the build gate's folder and the simulators.

An empty name reads as left out.

## A clone's own settings

The main checkout's `.dev/.env`, which git ignores, takes two lines beyond the ones the [process doc](development-process.md) gives it.

### A value in `DEV_FLOW_REVIEWER_ENV`

A reviewer runs in a fresh environment, with each variable this line names, separated by spaces or commas:

- `NAME` gives the reviewer the session's value, and nothing when the session doesn't set it.
- `NAME=value` gives it that value, whatever the session has. A leading `~/` is read from `HOME`.

A value works for the folders the CLIs sign in under too, so a reviewer can sign in to another account than the session's: `DEV_FLOW_REVIEWER_ENV="CODEX_HOME=~/.codex-work HTTPS_PROXY"`.

### `DEV_FLOW_FRAMEWORK_VAULT`

A run's review logs dev-flow-work's findings in the folder `./Scripts/config.sh frameworkVault` prints, which `~/.config/dev-flow/settings` names for the whole computer. The same line in the clone's `.dev/.env` wins, whatever its value:

- A folder there is this clone's, so its findings never go to the computer's.
- An empty value names none, so `config.sh frameworkVault` exits 1 naming that file, and the findings go in the project's backlog, marked as dev-flow-work's.
