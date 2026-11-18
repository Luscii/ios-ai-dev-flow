Kind: patch

- `changes.sh release` lists a version's migrations that start `Before the bump` first under its `### Migration`, then the others, each in the order their PRs merged, so a project that works down the list runs every step on the version before ahead of the bump. A `- Migration:` with no text on its line is placed bullet by bullet, so a step before the bump among its bullets goes first while the others keep their place. 7.0.0's step that moves `project.vault`, which must run on 6.0.0, came fourth of five. dev-flow-work's changelog rule and the process doc's Releases say so.
- Migration: none.
