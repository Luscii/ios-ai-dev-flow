Kind: minor

- `./Scripts/sync-worktrees.sh <worktree>` brings a worktree with no `.dev/config.json` or `Scripts/dev` of its own, as a private layer's that `wt.sh new` didn't make, the main checkout's first, so the setup `Docs/options.md` gives runs there. It syncs each worktree by its own config's `sync` list, the main checkout's for one with none, wherever it runs. `wt.sh new` sets a private layer's worktree up through it, with no copy of its own, and a sync that fails names the sync again by the main checkout's bootstrap in every layout.
- In a project, S4's and S5's comparison with what install writes refuses to run while `DEV_FLOW_PATH` is set, since the tool is then built from the override, whose commands give the shims and the block, and refuses a setup install wrote from the override once it's unset, naming install, so no PR merges a setup the pin doesn't write. dev-flow-work's own checkout never reads the override, so its install, doctor and setup check read the same `Templates/` and `Skills/`.
- S4's and S5's comparison refuses a `core.hooksPath` that isn't the flow's, as `dev doctor` does, so the git hooks can't be off while a task passes.
- The bootstrap's first build keeps a proxy's and SSH's variables, `HTTPS_PROXY`, `SSH_AUTH_SOCK` and `GIT_SSH_COMMAND` among them, which a pin's fetch may need, and still drops the rest, as an Xcode build phase's.
- The process doc and the README no longer say a second clone gives its config its own `project.name`, which names its workspace, project and scheme too. `Docs/options.md` says a pin that isn't exact stops install once the bootstrap's build has resolved it.
- Migration: none.

## History

- **2026-11-18**: dev-flow-work's own `AGENTS.md` takes its block from `dev install`, as a project's does, with this repository's own sections outside it, over a hand copy `test-install.sh` held equal to the template's, as the developer decided at the review of 7.0.1.
- **2026-11-19**: in a project, S4's and S5's setup check refuses to run while `DEV_FLOW_PATH` is set, as the developer chose ("Refuse it") over building the pinned tool and running its doctor, since the running tool, built from the override, gives the shims and the block its own commands.
- **2026-11-19**: the sync reads each worktree's own config's `sync` list, the main checkout's for one with none, as the developer chose ("Each worktree's own list") over a retry that names the worktree as `DEV_FLOW_ROOT`.
