Kind: major

- dev-flow-work is its own framework, cut from dev-flow at 5.0.1, and takes no more of dev-flow's releases. The sync procedure is gone. `merged.sh` tags every release's merge with its own version, and pushes no tag a merge brought in. `doctor.sh` names merge commits as a setting to turn off in the framework's own repository, as in a project's.
- A project pins the package by exact version, under the name `dev-flow-work` alone. Install stops on a pin that isn't an exact version, such as a commit, before it writes any of the project's files, once the bootstrap has built the tool. `doctor.sh` and S5's comparison report such a pin, with or without a `Package.resolved`. A thin package that names the package `dev-flow` pins no framework, so install stops where none resolved.
- The root package, the template's thin package, the docs, the rules, the skills and the tool's messages name dev-flow-work. The `DEV_FLOW_*` variables, `~/.config/dev-flow`, the `dev` command, the modules and the markers of the blocks install writes keep their names, so no project or computer renames one.
- The options are documented in `Docs/options.md`, in place of `Docs/fork-options.md`. Each keeps its behavior, and is off when left out.
- Migration:
  - Pin `dev-flow-work` by exact version in `Scripts/Tool/Package.swift`, as `exact: "<version>"` in place of `revision: "<commit>"`, then run `./Scripts/dev install`.
  - Read the options at `.dev/framework/Docs/options.md`, and point there any rule or note of the project's that links `Docs/fork-options.md`.

## History

- **2026-11-17**: dev-flow-work goes its own way from dev-flow, cut at 5.0.1: it takes no more syncs, releases its own versions from 6.0.0, is pinned by exact tag alone, and is named dev-flow-work in its package and texts while its variables, settings folder and command keep their names. A pin by commit is refused in install, after the bootstrap's build, since the tool that knows the rule is what the bootstrap builds.
