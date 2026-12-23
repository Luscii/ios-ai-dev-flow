Kind: minor

- A private layer writes the agents' hook and Claude's auto memory off to `.claude/settings.local.json`, which git doesn't track, as it writes the flow's rules to `AGENTS.local.md`. Install merges them with what's already there, such as the permissions Claude Code saves. A team that tracks its `.claude/settings.json` no longer stops install, and its file stays as it is.
- `doctor.sh` and S5 check the private layer's `.claude/settings.local.json` for the hook and auto memory off.
- Migration: in a private layer, run `./Scripts/dev install`. Then, if install wrote `.claude/settings.json` on an earlier version, remove the flow's entries there, the `dev pre-tool-use` hook and `autoMemoryEnabled`, or the whole file when it holds nothing else. Until then, Claude Code runs the hook twice.

## History

- **2026-12-02**: A private layer writes Claude's settings to `.claude/settings.local.json`, as it writes the flow's rules to `AGENTS.local.md`, so a team may track `.claude/settings.json`. Install merges into the file and never overwrites it, since Claude Code saves a developer's permissions there.
