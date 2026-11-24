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
- **No shim over a tracked script.** A team's `Scripts/build.sh` stays the team's, and the flow's command of that name runs by the bootstrap, `./Scripts/dev build`. The commands table in the flow's rules names it that way.
- **Any other tracked file where install writes or removes stops it** before anything is written, naming each:
  - the bootstrap, a git hook, a skill's link or the process doc's;
  - a file it merges the flow's entries into: `AGENTS.local.md`, `.claude/settings.json`, `.codex/config.toml` and `.mcp.json`;
  - a link or a shim of a command the tool no longer has, which it would remove;
  - anything under `Scripts/Tool`, where resolving the pin writes.
- **The flow's rules go in `AGENTS.local.md`**, not `AGENTS.md`. The team's `AGENTS.md` points at it, or the project's agents read it some other way.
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
