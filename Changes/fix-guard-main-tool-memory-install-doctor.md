Kind: minor

- Every checkout's agents' hook runs the main checkout's tool, built from `main`, in Claude's settings and in Codex's block, as dev-flow's own did, so neither a branch's edits nor a build of its own that fails decides whether its session is guarded. A branch that bumps the pin guards with `main`'s version until it merges.
  - install replaces an earlier version's guard entry, 4.0.1's of the worktree's own tool among them, where it would have kept it beside the new one as the project's own, and the hook would have run twice. It also replaces a guard entry whose timeout is under 600 seconds or missing, which doctor now fails.
  - When the main checkout's tool can't build, the call runs, as before, and the hook now tells the agent so, with the build log's path, through the `additionalContext` both CLIs give it.
- install writes `autoMemoryEnabled: false` in every checkout's `.claude/settings.json`, among the project's own keys, so Claude neither reads nor writes its auto memory there and no flow rule lives in an agent's private memory. doctor fails a checkout without it.
- install refuses, changing nothing:
  - a project's own git hook at `Scripts/hooks/<name>`, told by the tool's call every version's hook makes, as it refuses a project's own shim;
  - a `core.hooksPath` set to another folder, whose hooks the flow's would stop running, naming it for the developer;
  - a project with no `.dev/config.json`, where it removed every skill link.
- install writes through a symlinked file it manages, such as `AGENTS.md` linked to `CLAUDE.md`, and leaves one whose target already holds its text, where it replaced the link with a copy.
- install removes a shim of a command the tool no longer has, which doctor and S5 name.
- doctor and S5 compare the `.dev/framework` link by physical paths, so a project reached through a symlinked folder passes, where it was blamed on `DEV_FLOW_PATH`.
- doctor names `./Scripts/dev install` only for the problems install fixes: one it refuses, such as unreadable settings, `disableAllHooks`, Codex's entries from before 3.0.0 or an `AGENTS.md` block with one marker, names its own fix, the block's as install does.
- doctor fails `disableAllHooks` in `.claude/settings.local.json`, as in `.claude/settings.json`.
- doctor reads a config's platforms as `config.sh platforms` prints them, `ios` when it lists none, so such a project needs its `verify-ui` step too.
- The tool's root comes from `DEV_FLOW_ROOT`, which the git hooks set, never from a `PROJECT_ROOT` that another tool, such as direnv, exports.
- The refusal of an argument of several lines says to give a sentence, as `--reason`'s, `--caption`'s or a note's, on one line, where it said to pass each value as its own argument.
- The bootstrap's failure line names the build log's real path.
- `dev deploy` with an argument it doesn't take exits 1. `suites.sh` stops when the engine doesn't build, where every suite then failed on its own build.
- No message hands the developer a command: the start's refusal of HEAD's broken config, and `merged.sh`'s warning for a main checkout it can't update, say to ask the developer.
- `flow.sh --context` refuses a file in the worktree that git neither tracks nor ignores, which would have gone into the PR.
- The README names `approved` among the commands and `.dev/.gitignore` among the files install writes, both configs' `about` say a ticket's task starts with `flow.sh start`, and `opening-pr` fetches and rebases with `git -C`.
- Migration: none to run: the bump's install writes the new guard entries and `autoMemoryEnabled: false`. Codex asks each developer to trust the hook again, with `/hooks`, since its entry changed. A project with a git hook of its own in `Scripts/hooks/`, or a `core.hooksPath` of its own, gets the bump's install refused until the developer moves them.

## History

- **2026-11-15**: every checkout's agents' hook runs the main checkout's tool ("Always main's tool"), which removes the split between dev-flow's guard and a project's. The developer chose it once the principle of removing a special case over adding one came up, over their first choice that day, falling back to main's tool only when a worktree's own didn't build ("Fall back to main's tool"). It narrows the 2026-11-05 decision to fail open to the case where the main checkout's own build fails, which the hook now tells the agent.
- **2026-11-15**: install writes `autoMemoryEnabled: false` in each checkout's Claude settings ("Write it in projects"), since a project's Claude memory held a note of dev-flow's principles two days after the rule against it. The developer chose it for dev-flow's own checkout too ("Every checkout"), with no special case.
