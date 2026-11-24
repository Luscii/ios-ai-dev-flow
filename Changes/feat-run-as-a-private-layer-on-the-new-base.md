Kind: minor

- A project can run the flow over a team's repository with nothing of it tracked, as on 8.0.0. The config's `install.private`, `install.hooks`, `install.skipSkills` and `worktree.generate` are back, each off when left out, and `Docs/options.md` documents them.
  - With `install.private`, install writes and removes no tracked file, puts the flow's rules in `AGENTS.local.md`, writes no PR template, and adds what it writes to `.git/info/exclude`. A tracked file where it would write or remove stops it before anything is written. `doctor.sh` checks none of the repository's GitHub settings, and `merged.sh` records a PR merged by any method without a warning.
  - With `install.hooks`, a chain hook runs the flow's hook first and the team's next, and passes through a hook only the team has.
  - With `install.skipSkills`, the named skills aren't linked.
  - `wt.sh new` brings a worktree with no config or bootstrap of its own the main checkout's, installs a private layer's by the bootstrap, and runs `worktree.generate` in place of `generate.sh --auto`.
- The bootstrap's build keeps a proxy's and SSH's variables, so a pin by an SSH URL resolves.
- A private layer differs from 8.0.0's in what two audits had added to it, which isn't back:
  - Install leaves no shim over any tracked script, `flow.sh` and `task.sh` included, where 8.0.0 stopped on those two. The block names such a command by the bootstrap, `./Scripts/dev <cmd>`, and every other one `./Scripts/<cmd>.sh`.
  - A tracked file is matched by its own path and case. Install doesn't follow a link among a destination's folders to a tracked file elsewhere.
  - Install doesn't check that a rule of the team's ignore files, such as `!Scripts/*.sh`, brings a path of the layer back into `git status`. `doctor.sh` still names a path git doesn't ignore.
  - A chain hook the config no longer asks for stays in `Scripts/hooks`, where it passes through to a hook that isn't there and exits 0.
  - `wt.sh new` doesn't name a `sync` list that lacks the thin package: the worktree's install fails, with the steps left.
- Migration: none.
